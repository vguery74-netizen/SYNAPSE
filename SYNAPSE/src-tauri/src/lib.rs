//! SYNAPSE côté Mac : la fenêtre, le raccourci global, le démarrage et les lancements.
mod admin;
mod budget;
mod colis;
mod courses;
mod ia;
mod identite;
mod kobo;
mod module;
mod store;
mod update;
mod widgets;

use std::{path::PathBuf, process::{Command, Stdio}};
use tauri::{menu::{Menu, MenuItem}, tray::TrayIconBuilder, AppHandle, Emitter, Manager};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

/// ~/Library/Application Support/Synapse/config.json
fn config_path(app: &AppHandle) -> Result<PathBuf, String> {
    Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse").join("config.json"))
}

#[derive(serde::Serialize)]
struct Loaded { text: Option<String>, notice: Option<String> }

#[tauri::command]
fn load_config(app: AppHandle) -> Result<Loaded, String> {
    let (text, notice) = store::load(&config_path(&app)?)?;
    Ok(Loaded { text, notice })
}

#[tauri::command]
fn save_config(app: AppHandle, text: String) -> Result<(), String> { store::save(&config_path(&app)?, &text) }

/// Lance un outil enregistré. L'interface ne donne que son identifiant : la cible vient de config.json.
#[tauri::command(async)]
fn launch(app: AppHandle, id: String) -> Result<(), String> {
    let text = store::load(&config_path(&app)?)?.0.ok_or("Aucun outil enregistré")?;
    let tool = store::find(&text, &id)?;
    if tool.kind == store::Kind::Module && tool.target == "kobo" { return kobo::open(&app); }
    // Courses est un écran de SYNAPSE : l'interface l'affiche elle-même.
    if tool.kind == store::Kind::Module && tool.target == "courses" { return Ok(()); }
    let plan = store::plan(&tool, &app.path().home_dir().map_err(|e| e.to_string())?)?;
    let mut cmd = Command::new(plan.program);
    cmd.args(&plan.args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    if tool.kind == store::Kind::Script {
        // Un script peut durer : on ne l'attend pas, mais on relève sa fin pour ne pas laisser de processus mort.
        let mut child = cmd.spawn().map_err(|e| format!("{} : {e}", tool.name))?;
        std::thread::spawn(move || child.wait());
        return Ok(());
    }
    match cmd.status() {
        Ok(s) if s.success() => Ok(()),
        Ok(_) => Err(format!("{} est introuvable sur ce Mac", tool.name)),
        Err(e) => Err(format!("{} : {e}", tool.name)),
    }
}

/// Le nom de l'essai automatique en cours, vide en temps normal. Hors essai, rien n'est écrit.
#[tauri::command]
fn trial() -> String { std::env::var("SYNAPSE_ESSAI").unwrap_or_default() }
#[tauri::command]
fn trace(text: String) { if !trial().is_empty() { eprintln!("ESSAI {}", text.chars().take(2000).collect::<String>()); } }

#[tauri::command]
fn hide_window(app: AppHandle) { hide(&app) }

/// Applique le raccourci et le démarrage automatique. Rend un message si l'un des deux n'a pas pu l'être.
#[tauri::command]
fn apply_preferences(app: AppHandle, shortcut: String, launch_at_login: bool, open_kobo_on_plug: bool) -> Option<String> {
    kobo::ON_PLUG.store(open_kobo_on_plug, std::sync::atomic::Ordering::Relaxed);
    let mut problem = None;
    let keys = app.global_shortcut();
    let _ = keys.unregister_all();
    if keys.register(shortcut.as_str()).is_err() {
        let other = if shortcut == "Alt+Space" { "Super+Shift+Space" } else { "Alt+Space" };
        problem = Some(match keys.register(other) {
            Ok(_) => "Raccourci déjà pris par une autre app : l'autre raccourci est actif".to_string(),
            Err(_) => "Aucun raccourci disponible : utilisez l'icône de la barre des menus".to_string(),
        });
    }
    // En développement, l'app n'est pas installée : on ne l'inscrit pas au démarrage.
    if !cfg!(debug_assertions) {
        let auto = app.autolaunch();
        if auto.is_enabled().unwrap_or(false) != launch_at_login {
            let done = if launch_at_login { auto.enable() } else { auto.disable() };
            if done.is_err() { problem = Some("Le démarrage automatique n'a pas pu être réglé".into()); }
        }
    }
    problem
}

/// Place la fenêtre au-dessus du Dock et de la barre des menus, sur tout l'écran, dans tous les espaces.
/// À appeler depuis le fil principal.
#[cfg(target_os = "macos")]
fn cover_screen(w: &tauri::WebviewWindow) {
    use objc2_app_kit::{NSWindow, NSWindowCollectionBehavior as Behavior};
    const ABOVE_MENU_BAR: isize = 25;
    let Ok(raw) = w.ns_window() else { return };
    // La fenêtre appartient à Tauri et vit aussi longtemps que l'app.
    let window: &NSWindow = unsafe { &*(raw as *const NSWindow) };
    window.setLevel(ABOVE_MENU_BAR);
    window.setCollectionBehavior(Behavior::CanJoinAllSpaces | Behavior::FullScreenAuxiliary | Behavior::Stationary);
    if let Some(screen) = window.screen() { window.setFrame_display(screen.frame(), true); }
}

/// Fait passer la fenêtre au-dessus de tout, ou à la hauteur d'une fenêtre ordinaire.
fn set_above(app: &AppHandle, above: bool) {
    #[cfg(target_os = "macos")]
    if let Some(w) = app.get_webview_window("main") {
        let _ = app.run_on_main_thread(move || {
            if above { return cover_screen(&w); }
            let Ok(raw) = w.ns_window() else { return };
            unsafe { &*(raw as *const objc2_app_kit::NSWindow) }.setLevel(0);
        });
    }
    #[cfg(not(target_os = "macos"))]
    let _ = (app, above);
}

/// Une icône dans le Dock tant qu'au moins une vraie fenêtre est ouverte. Chaque ouverture a sa fermeture.
fn in_dock(app: &AppHandle, opened: bool) {
    use std::sync::atomic::{AtomicIsize, Ordering};
    static WINDOWS: AtomicIsize = AtomicIsize::new(0);
    let left = if opened { WINDOWS.fetch_add(1, Ordering::SeqCst) + 1 } else { WINDOWS.fetch_sub(1, Ordering::SeqCst) - 1 };
    #[cfg(target_os = "macos")]
    let _ = app.set_activation_policy(if left > 0 { tauri::ActivationPolicy::Regular } else { tauri::ActivationPolicy::Accessory });
    #[cfg(not(target_os = "macos"))]
    let _ = (app, left);
}

fn show(app: &AppHandle) {
    let Some(w) = app.get_webview_window("main") else { return };
    // Couvre l'écran où se trouve le curseur.
    let monitor = app.cursor_position().ok().and_then(|p| app.monitor_from_point(p.x, p.y).ok().flatten()).or_else(|| w.primary_monitor().ok().flatten());
    if let Some(m) = monitor { let _ = w.set_position(*m.position()); let _ = w.set_size(*m.size()); }
    let _ = w.show();
    #[cfg(target_os = "macos")]
    { let window = w.clone(); let _ = app.run_on_main_thread(move || cover_screen(&window)); }
    let _ = w.set_focus();
    let _ = w.emit("shown", ());
}
fn hide(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") { let _ = w.hide(); }
    // Rend la main à l'app précédente. Si Courses U ou Kobo Manager est ouvert, c'est lui qui passe devant.
    if let Some(w) = [courses::WINDOW, kobo::WINDOW].iter().find_map(|n| app.get_webview_window(n)) { let _ = w.set_focus(); return; }
    #[cfg(target_os = "macos")]
    let _ = app.hide();
}
fn toggle(app: &AppHandle) {
    let up = app.get_webview_window("main").map(|w| w.is_visible().unwrap_or(false) && w.is_focused().unwrap_or(false)).unwrap_or(false);
    if up { hide(app) } else { #[cfg(target_os = "macos")] let _ = app.show(); show(app) }
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| show(app)))
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .plugin(tauri_plugin_global_shortcut::Builder::new().with_handler(|app, _, e| if e.state == ShortcutState::Pressed { toggle(app) }).build())
        .invoke_handler(tauri::generate_handler![load_config, save_config, launch, hide_window, trial, trace, apply_preferences, ia::ai_run, ia::ai_stop, ia::copy_text, budget::budget_glance, budget::stock_glance,
            admin::admin_state, admin::admin_glance, admin::admin_save, admin::admin_folder, admin::admin_keep, admin::admin_ignore, admin::admin_attach, admin::admin_open, admin::admin_mail, admin::admin_prism,
            courses::courses_state, courses::courses_add, courses::courses_fix, courses::courses_edit, courses::courses_reread, courses::courses_hide, courses::courses_show, courses::courses_site, courses::courses_logout,
            identite::identity_status, identite::identity_create,
            colis::colis_glance, colis::colis_done, colis::colis_open, colis::colis_key, colis::colis_has_key, colis::colis_forget,
            widgets::kobo_glance, widgets::agenda_glance, widgets::mail_glance, widgets::home_scenes, widgets::home_run, widgets::news, widgets::open_article, widgets::open_mail, widgets::open_widget,
            update::update_status, update::update_check, update::update_install, update::update_restore, update::update_login, update::update_login_stop])
        .manage(ia::Running::default())
        .manage(update::Login::default())
        .manage(kobo::Service::default())
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            let open = MenuItem::with_id(app, "open", "Afficher SYNAPSE", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quitter", true, None::<&str>)?;
            TrayIconBuilder::new()
                .icon_templated(tauri::include_image!("icons/tray.png"))
                .tooltip("SYNAPSE")
                .menu(&Menu::with_items(app, &[&open, &quit])?)
                .on_menu_event(|app, e| match e.id.as_ref() { "open" => { #[cfg(target_os = "macos")] let _ = app.show(); show(app) } "quit" => app.exit(0), _ => {} })
                .build(app)?;
            show(app.handle());
            kobo::watch(app.handle().clone(), hide);
            // Pour les essais automatiques : ouvre Kobo Manager comme le ferait un clic.
            if std::env::var_os("SYNAPSE_ESSAI_KOBO").is_some() {
                let app = app.handle().clone();
                std::thread::spawn(move || { std::thread::sleep(std::time::Duration::from_secs(3)); if let Err(e) = kobo::open(&app) { eprintln!("{e}"); } hide(&app); });
            }
            // De même, ouvre la fenêtre Courses U, sur une page locale.
            if std::env::var_os("SYNAPSE_ESSAI_COURSES").is_some() {
                let app = app.handle().clone();
                std::thread::spawn(move || { std::thread::sleep(std::time::Duration::from_secs(3)); if let Err(e) = courses::courses_site(app) { eprintln!("COURSES {e}"); } });
            }
            // De même, met PRISM à jour comme le bouton des paramètres.
            if std::env::var_os("SYNAPSE_ESSAI_PRISM").is_some() {
                let app = app.handle().clone();
                std::thread::spawn(move || eprintln!("MAJ {:?}", update::update_install(app, "prism".into())));
            }
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("SYNAPSE n'a pas pu démarrer");
}
