//! Kobo Manager dans une fenêtre de SYNAPSE. Le service (KOBO/service.py) vit le temps de la fenêtre.
//! La page n'a accès à aucune commande de SYNAPSE : elle ne parle qu'à son service, sur 127.0.0.1.
use std::{io::{BufRead, BufReader}, process::{Child, Command, Stdio}, sync::{atomic::{AtomicBool, Ordering}, Mutex}, time::Duration};
use tauri::{webview::NewWindowResponse, AppHandle, Manager, Url, WebviewUrl, WebviewWindowBuilder, WindowEvent};

pub const WINDOW: &str = "kobo";

#[derive(Default)]
pub struct Service(Mutex<Option<Child>>);
impl Service {
    /// Ferme l'entrée du service : il finit l'écriture en cours, puis s'arrête. Jamais d'arrêt forcé, la liseuse est peut-être en train d'être modifiée.
    fn stop(&self) {
        let mut slot = self.0.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(mut child) = slot.take() { drop(child.stdin.take()); let _ = child.wait(); }
    }
    fn start(&self) -> Result<u16, String> {
        self.stop();
        let path = std::env::current_exe().map_err(|e| e.to_string())?.with_file_name("synapse-kobo");
        let problem = || "Kobo Manager n'a pas démarré.".to_string();
        let mut child = Command::new(path).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().map_err(|_| problem())?;
        let mut line = String::new();
        if let Some(out) = child.stdout.take() { let _ = BufReader::new(out).read_line(&mut line); }
        *self.0.lock().unwrap_or_else(|e| e.into_inner()) = Some(child);
        port(&line).inspect_err(|_| self.stop())
    }
}

fn port(line: &str) -> Result<u16, String> {
    let answer: serde_json::Value = serde_json::from_str(line).map_err(|_| "Kobo Manager n'a pas démarré.".to_string())?;
    if let Some(error) = answer["error"].as_str() { return Err(error.into()); }
    answer["port"].as_u64().and_then(|p| u16::try_from(p).ok()).filter(|p| *p >= 1024).ok_or_else(|| "Kobo Manager n'a pas démarré.".into())
}

/// La fenêtre ne quitte jamais son service. Un lien https s'ouvre dans le navigateur.
fn stays(url: &Url, port: u16) -> bool { url.scheme() == "http" && url.host_str() == Some("127.0.0.1") && url.port() == Some(port) }
fn outside(url: &Url) { if url.scheme() == "https" { let _ = Command::new("/usr/bin/open").arg(url.as_str()).status(); } }

/// Ouvre la fenêtre, ou la ramène devant. À ne pas appeler depuis le fil principal.
pub fn open(app: &AppHandle) -> Result<(), String> {
    // Un clic et un branchement au même moment n'ouvrent qu'une fenêtre, et un seul service.
    static ONE: Mutex<()> = Mutex::new(());
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(w) = app.get_webview_window(WINDOW) {
        let _ = w.unminimize(); let _ = w.show(); let _ = w.set_focus();
        return Ok(());
    }
    let service = app.state::<Service>();
    let port = service.start()?;
    let url = Url::parse(&format!("http://127.0.0.1:{port}/")).map_err(|e| e.to_string())?;
    // Une vraie fenêtre d'app, avec son icône dans le Dock tant qu'elle est ouverte.
    #[cfg(target_os = "macos")]
    let _ = app.set_activation_policy(tauri::ActivationPolicy::Regular);
    // Jamais plus grande que l'écran, Dock et barre des menus compris.
    let (width, height) = app.primary_monitor().ok().flatten().map(|m| m.size().to_logical::<f64>(m.scale_factor())).map_or((1280.0, 820.0), |s| ((s.width * 0.92).min(1280.0), (s.height * 0.82).min(860.0)));
    let window = WebviewWindowBuilder::new(app, WINDOW, WebviewUrl::External(url)).title("Kobo Manager").inner_size(width, height).min_inner_size(760.0, 520.0).center()
        .disable_drag_drop_handler() // pour déposer des livres dans la page
        .on_navigation(move |url| { let ok = stays(url, port); if !ok { outside(url); } ok })
        .on_new_window(|url, _| { outside(&url); NewWindowResponse::Deny })
        .build();
    let window = match window { Ok(w) => w, Err(e) => { closed(app); return Err(e.to_string()); } };
    let handle = app.clone();
    window.on_window_event(move |event| if matches!(event, WindowEvent::Destroyed) { closed(&handle); });
    let _ = window.set_focus();
    Ok(())
}

/// Réglage « Ouvrir Kobo quand la liseuse est branchée ». Faux tant que les préférences ne sont pas lues.
pub static ON_PLUG: AtomicBool = AtomicBool::new(false);

/// Les liseuses présentes : seulement des noms de volumes, aucun fichier n'est lu. Même règle que le widget.
fn readers() -> Vec<String> {
    let names = std::fs::read_dir("/Volumes").map(|d| d.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect::<Vec<_>>()).unwrap_or_default();
    names.into_iter().filter(|n| is_reader(n)).collect()
}
fn is_reader(name: &str) -> bool { let n = name.to_uppercase(); n.starts_with("KOBO") || n.starts_with("TOLINO") }
/// Vrai pour une liseuse qui vient d'arriver, pas pour celle qui était déjà là.
fn arrived(before: &[String], now: &[String]) -> bool { now.iter().any(|n| !before.contains(n)) }

/// Ouvre Kobo Manager quand une liseuse est branchée. `ready` range SYNAPSE une fois la fenêtre ouverte.
pub fn watch(app: AppHandle, ready: fn(&AppHandle)) {
    std::thread::spawn(move || {
        let mut before = readers();
        loop {
            std::thread::sleep(Duration::from_secs(2));
            let now = readers();
            if arrived(&before, &now) && ON_PLUG.load(Ordering::Relaxed) {
                match open(&app) { Ok(()) => ready(&app), Err(e) => eprintln!("Kobo : {e}") }
            }
            before = now;
        }
    });
}

fn closed(app: &AppHandle) {
    #[cfg(target_os = "macos")]
    let _ = app.set_activation_policy(tauri::ActivationPolicy::Accessory);
    let app = app.clone();
    std::thread::spawn(move || app.state::<Service>().stop());
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ports() {
        assert_eq!(port("{\"port\": 8765}\n"), Ok(8765));
        assert_eq!(port("{\"error\": \"non\"}").unwrap_err(), "non");
        for bad in ["", "x", "{}", "{\"port\": 80}", "{\"port\": 99999}"] { assert!(port(bad).is_err()); }
    }
    #[test]
    fn a_reader_is_seen_once_when_it_arrives() {
        let v = |l: &[&str]| l.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        for yes in ["KOBOeReader", "kobo", "TOLINO", "Tolino 1"] { assert!(is_reader(yes)); }
        for no in ["Macintosh HD", "Ma KOBO", "USB", ""] { assert!(!is_reader(no)); }
        assert!(arrived(&v(&[]), &v(&["KOBOeReader"])));
        assert!(!arrived(&v(&["KOBOeReader"]), &v(&["KOBOeReader"])));
        assert!(!arrived(&v(&["KOBOeReader"]), &v(&[])));
        assert!(arrived(&v(&["KOBOeReader"]), &v(&["KOBOeReader", "TOLINO"])));
    }
    #[test]
    fn the_window_stays_home() {
        let is = |u: &str| stays(&Url::parse(u).unwrap(), 8765);
        assert!(is("http://127.0.0.1:8765/"));
        for no in ["http://127.0.0.1:8766/", "https://127.0.0.1:8765/", "http://127.0.0.1.exemple.invalid:8765/", "https://openlibrary.org/", "file:///etc/passwd"] { assert!(!is(no)); }
    }
}
