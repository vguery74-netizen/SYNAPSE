//! Les mises à jour : l'outil officiel de GitHub, livré dans l'app, cherche la dernière version dans le dépôt du projet.
//! Rien ne s'installe sans un clic. SYNAPSE ne voit jamais la clé de connexion : l'outil de GitHub la garde lui-même.
use std::{fs, io::{BufRead, BufReader}, path::{Path, PathBuf}, process::{Child, Command, Stdio}, sync::Mutex};
use tauri::{ipc::Channel, AppHandle, Manager, State};

const REPO: &str = "vguery74-netizen/SYNAPSE";
const TAG: &str = "synapse-";
const APP: &str = "SYNAPSE.app";
const ID: &str = "app.synapse.hub";
const LOGIN_PAGE: &str = "https://github.com/login/device";

/// Le numéro de cette version, posé par GitHub à la compilation. Zéro pour une version d'essai.
fn build() -> u64 { option_env!("SYNAPSE_BUILD").and_then(|b| b.parse().ok()).unwrap_or(0) }

/// La connexion en cours : une seule à la fois.
#[derive(Default)]
pub struct Login(Mutex<Option<Child>>);
impl Login {
    fn stop(&self) { if let Some(mut child) = self.0.lock().unwrap_or_else(|e| e.into_inner()).take() { let _ = child.kill(); let _ = child.wait(); } }
}

#[derive(Debug, PartialEq, serde::Serialize)]
pub struct Release { build: u64, date: String, #[serde(skip)] asset: u64, #[serde(skip)] sha256: String }

/// La version la plus récente parmi celles du dépôt : numéro, date, fichier et empreinte.
fn newest(json: &[u8]) -> Result<Option<Release>, String> {
    let list: Vec<serde_json::Value> = serde_json::from_slice(json).map_err(|_| "Réponse de GitHub illisible.".to_string())?;
    Ok(list.iter().filter_map(|r| {
        if r["draft"] == true || r["prerelease"] == true { return None; }
        let build = r["tag_name"].as_str()?.strip_prefix(TAG)?.parse().ok()?;
        let asset = r["assets"].as_array()?.iter().find(|a| a["name"] == "SYNAPSE.zip")?;
        let sha256 = asset["digest"].as_str()?.strip_prefix("sha256:")?.to_string();
        Some(Release { build, date: r["published_at"].as_str()?.chars().take(10).collect(), asset: asset["id"].as_u64()?, sha256 })
    }).max_by_key(|r| r.build))
}

fn gh() -> Result<Command, String> {
    let mut cmd = Command::new(std::env::current_exe().map_err(|e| e.to_string())?.with_file_name("gh"));
    cmd.env("GH_PROMPT_DISABLED", "1").env("GH_NO_UPDATE_NOTIFIER", "1").env("NO_COLOR", "1").stdin(Stdio::null());
    Ok(cmd)
}

fn connected() -> bool {
    // La réponse contient la clé : elle est jetée, seul le succès compte.
    gh().map(|mut c| c.args(["auth", "token", "--hostname", "github.com"]).stdout(Stdio::null()).stderr(Stdio::null()).status().map(|s| s.success()).unwrap_or(false)).unwrap_or(false)
}

/// Ce que l'erreur de l'outil de GitHub veut dire pour l'utilisateur.
fn reason(error: &str) -> String {
    if error.contains("401") || error.contains("auth login") { "La connexion à GitHub n'est plus valable. Connectez-vous de nouveau." }
    else if error.contains("404") || error.contains("403") { "Le dépôt de SYNAPSE est introuvable avec ce compte GitHub." }
    else { "GitHub ne répond pas. Vérifiez la connexion à Internet." }.into()
}

fn latest() -> Result<Option<Release>, String> {
    let out = gh()?.args(["api", &format!("repos/{REPO}/releases?per_page=30")]).output().map_err(|_| "L'outil de GitHub n'a pas démarré.".to_string())?;
    if out.status.success() { newest(&out.stdout) } else { Err(reason(&String::from_utf8_lossy(&out.stderr))) }
}

fn folder(app: &AppHandle) -> Result<PathBuf, String> { Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse")) }
fn previous(app: &AppHandle) -> Result<PathBuf, String> { Ok(folder(app)?.join("version-precedente.zip")) }

/// L'app installée, ou la raison pour laquelle elle ne peut pas se remplacer.
fn installed(exe: &Path) -> Result<PathBuf, String> {
    let bundle = exe.ancestors().find(|p| p.extension().is_some_and(|e| e == "app")).ok_or("Cette version d'essai ne se met pas à jour.")?;
    if bundle.to_string_lossy().contains("/AppTranslocation/") { return Err("Quittez SYNAPSE, glissez-la dans le dossier Applications, puis rouvrez-la.".into()); }
    Ok(bundle.into())
}

fn run(program: &str, args: &[&std::ffi::OsStr], problem: &str) -> Result<String, String> {
    match Command::new(program).args(args).output() {
        Ok(o) if o.status.success() => Ok(String::from_utf8_lossy(&o.stdout).trim().to_string()),
        _ => Err(problem.to_string()),
    }
}

/// Remplace l'app par celle de l'archive. L'app en place est gardée dans `keep` ; au moindre problème, elle reste ou revient.
fn replace(bundle: &Path, zip: &Path, keep: &Path, work: &Path) -> Result<(), String> {
    let space = "Pas assez de place sur le disque pour la mise à jour.";
    let _ = fs::remove_dir_all(work);
    fs::create_dir_all(work).map_err(|e| e.to_string())?;
    let (new, old, saved) = (work.join("nouvelle"), work.join("ancienne.app"), work.join("ancienne.zip"));
    run("/usr/bin/ditto", &["-x".as_ref(), "-k".as_ref(), zip.as_ref(), new.as_ref()], "L'archive est abîmée. Rien n'a changé.")?;
    let new = new.join(APP);
    run("/usr/bin/codesign", &["--verify".as_ref(), "--deep".as_ref(), "--strict".as_ref(), new.as_ref()], "L'app reçue est abîmée. Rien n'a changé.")?;
    let id = run("/usr/bin/plutil", &["-extract".as_ref(), "CFBundleIdentifier".as_ref(), "raw".as_ref(), new.join("Contents/Info.plist").as_ref()], "L'app reçue est abîmée. Rien n'a changé.")?;
    if id != ID { return Err("Le fichier reçu n'est pas SYNAPSE. Rien n'a changé.".into()); }
    run("/usr/bin/ditto", &["-c".as_ref(), "-k".as_ref(), "--keepParent".as_ref(), bundle.as_ref(), saved.as_ref()], space)?;
    let refused = "macOS refuse le remplacement. Autorisez SYNAPSE dans Réglages Système, Confidentialité et sécurité, Gestion des apps. Rien n'a changé.";
    fs::rename(bundle, &old).map_err(|_| refused.to_string())?;
    if fs::rename(&new, bundle).is_err() {
        return Err(if fs::rename(&old, bundle).is_ok() { refused.into() } else { format!("Le remplacement a échoué. L'ancienne app est ici : {}", old.display()) });
    }
    let _ = fs::rename(&saved, keep);
    let _ = fs::remove_dir_all(work);
    Ok(())
}

/// Rouvre l'app une fois celle-ci fermée.
fn relaunch(app: &AppHandle, bundle: &Path) -> Result<(), String> {
    Command::new("/bin/sh").args(["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "synapse", &std::process::id().to_string()])
        .arg(bundle).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().map_err(|_| "La mise à jour est installée. Quittez puis rouvrez SYNAPSE.".to_string())?;
    app.exit(0);
    Ok(())
}

#[derive(serde::Serialize)]
pub struct Status { build: u64, connected: bool, previous: bool }

#[tauri::command(async)]
pub fn update_status(app: AppHandle) -> Result<Status, String> { Ok(Status { build: build(), connected: connected(), previous: previous(&app)?.exists() }) }

/// La version plus récente que celle-ci, s'il y en a une.
#[tauri::command(async)]
pub fn update_check() -> Result<Option<Release>, String> { Ok(latest()?.filter(|r| r.build > build())) }

#[tauri::command(async)]
pub fn update_install(app: AppHandle) -> Result<(), String> {
    let bundle = installed(&std::env::current_exe().map_err(|e| e.to_string())?)?;
    let release = latest()?.filter(|r| r.build > build()).ok_or("SYNAPSE est déjà à jour.")?;
    let zip = folder(&app)?.join("telechargement.zip");
    let done = (|| {
        let file = fs::File::create(&zip).map_err(|e| e.to_string())?;
        let out = gh()?.args(["api", "-H", "Accept: application/octet-stream", &format!("repos/{REPO}/releases/assets/{}", release.asset)])
            .stdout(file).stderr(Stdio::piped()).output().map_err(|e| e.to_string())?;
        if !out.status.success() { return Err(reason(&String::from_utf8_lossy(&out.stderr))); }
        let sum = run("/usr/bin/shasum", &["-a".as_ref(), "256".as_ref(), zip.as_ref()], "Le contrôle du fichier a échoué.")?;
        if sum.split_whitespace().next() != Some(release.sha256.as_str()) { return Err("Le téléchargement est incomplet. Rien n'a changé.".into()); }
        replace(&bundle, &zip, &previous(&app)?, &folder(&app)?.join("mise-a-jour"))
    })();
    let _ = fs::remove_file(&zip);
    done?;
    relaunch(&app, &bundle)
}

#[tauri::command(async)]
pub fn update_restore(app: AppHandle) -> Result<(), String> {
    let (bundle, keep) = (installed(&std::env::current_exe().map_err(|e| e.to_string())?)?, previous(&app)?);
    if !keep.exists() { return Err("Aucune version précédente n'est gardée.".into()); }
    replace(&bundle, &keep, &keep, &folder(&app)?.join("mise-a-jour"))?;
    relaunch(&app, &bundle)
}

/// Le code à usage unique affiché par l'outil de GitHub : « XXXX-XXXX ».
fn code(line: &str) -> Option<&str> {
    line.split_whitespace().find(|w| w.len() == 9 && w.as_bytes()[4] == b'-' && w.bytes().enumerate().all(|(i, b)| i == 4 || b.is_ascii_uppercase() || b.is_ascii_digit()))
}

/// Connexion à GitHub dans le navigateur. `on_code` reçoit le code à y saisir ; la commande se termine une fois connecté.
#[tauri::command(async)]
pub fn update_login(app: AppHandle, login: State<'_, Login>, on_code: Channel<String>) -> Result<(), String> {
    login.stop();
    let mut child = gh()?.args(["auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web", "--skip-ssh-key"])
        .stdout(Stdio::null()).stderr(Stdio::piped()).spawn().map_err(|_| "L'outil de GitHub n'a pas démarré.".to_string())?;
    let output = child.stderr.take();
    *login.0.lock().unwrap_or_else(|e| e.into_inner()) = Some(child);
    let mut shown = false;
    for line in output.into_iter().flat_map(|o| BufReader::new(o).lines().map_while(Result::ok)) {
        let Some(code) = code(&line).filter(|_| !shown) else { continue };
        shown = true;
        let _ = crate::ia::copy_text(code.into());
        let _ = on_code.send(code.into());
        // Le navigateur doit passer devant SYNAPSE, qui couvre tout l'écran.
        crate::set_above(&app, false);
        let _ = Command::new("/usr/bin/open").arg(LOGIN_PAGE).status();
    }
    let ended = login.0.lock().unwrap_or_else(|e| e.into_inner()).take().and_then(|mut c| c.wait().ok());
    if shown { crate::set_above(&app, true); }
    match ended {
        Some(s) if s.success() && connected() => { crate::show(&app); Ok(()) }
        None => Err("Connexion interrompue.".into()),
        _ => Err("La connexion à GitHub n'a pas abouti. Réessayez.".into()),
    }
}

#[tauri::command]
pub fn update_login_stop(login: State<'_, Login>) { login.stop() }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn newest_release() {
        let one = |tag: &str, more: &str| format!(r#"{{"tag_name":"{tag}","published_at":"2026-12-28T09:00:00Z"{more},"assets":[{{"id":7,"name":"SYNAPSE.zip","digest":"sha256:ab"}}]}}"#);
        let list = format!("[{},{},{},{},{}]", one("synapse-9", ""), one("synapse-12", ""), one("synapse-40", r#","draft":true"#), one("prism-99", ""), r#"{"tag_name":"synapse-50","assets":[]}"#);
        assert_eq!(newest(list.as_bytes()).unwrap().unwrap(), Release { build: 12, date: "2026-12-28".into(), asset: 7, sha256: "ab".into() });
        assert_eq!(newest(b"[]").unwrap(), None);
        assert!(newest(b"{}").is_err());
    }

    #[test]
    fn code_and_places() {
        assert_eq!(code("! First copy your one-time code: AB12-9XYZ"), Some("AB12-9XYZ"));
        for no in ["", "Open this URL to continue", "ab12-9xyz", "ééé-é"] { assert_eq!(code(no), None); }
        assert_eq!(installed(Path::new("/Applications/SYNAPSE.app/Contents/MacOS/synapse")).unwrap(), Path::new("/Applications/SYNAPSE.app"));
        assert!(installed(Path::new("/tmp/synapse")).is_err());
        assert!(installed(Path::new("/private/var/x/AppTranslocation/1/d/SYNAPSE.app/Contents/MacOS/synapse")).unwrap_err().contains("Applications"));
    }

    /// Sur un Mac, avec de fausses apps : remplacement, retour en arrière, puis refus d'une archive étrangère ou abîmée.
    #[cfg(target_os = "macos")]
    #[test]
    fn replaces_and_comes_back() {
        let root = std::env::temp_dir().join(format!("synapse-maj-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let sh = |script: &str| assert!(Command::new("/bin/sh").args(["-ec", script]).current_dir(&root).status().unwrap().success());
        let make = |place: &str, id: &str, text: &str| sh(&format!(
            "mkdir -p {place}/SYNAPSE.app/Contents/MacOS; cp /bin/echo {place}/SYNAPSE.app/Contents/MacOS/synapse; mkdir -p {place}/SYNAPSE.app/Contents/Resources; echo {text} > {place}/SYNAPSE.app/Contents/Resources/v; \
             plutil -create xml1 {place}/SYNAPSE.app/Contents/Info.plist; plutil -insert CFBundleIdentifier -string {id} {place}/SYNAPSE.app/Contents/Info.plist; plutil -insert CFBundleExecutable -string synapse {place}/SYNAPSE.app/Contents/Info.plist; \
             codesign --force --sign - {place}/SYNAPSE.app; ditto -c -k --keepParent {place}/SYNAPSE.app {place}.zip"));
        fs::create_dir_all(&root).unwrap();
        make("en-place", ID, "1"); make("neuve", ID, "2"); make("autre", "app.autre", "3");
        let (bundle, keep, work) = (root.join("en-place").join(APP), root.join("garde.zip"), root.join("travail"));
        let version = || fs::read_to_string(bundle.join("Contents/Resources/v")).unwrap().trim().to_string();
        replace(&bundle, &root.join("neuve.zip"), &keep, &work).unwrap();
        assert_eq!(version(), "2");
        assert!(keep.exists() && !work.exists());
        replace(&bundle, &keep, &keep, &work).unwrap();
        assert_eq!(version(), "1");
        assert!(replace(&bundle, &root.join("autre.zip"), &keep, &work).unwrap_err().contains("pas SYNAPSE"));
        fs::write(root.join("abime.zip"), "x").unwrap();
        assert!(replace(&bundle, &root.join("abime.zip"), &keep, &work).is_err());
        assert_eq!(version(), "1");
        let _ = fs::remove_dir_all(&root);
    }
}
