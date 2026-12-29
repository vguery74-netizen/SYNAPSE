//! Les mises à jour : l'outil officiel de GitHub, livré dans l'app, cherche la dernière version dans le dépôt du projet.
//! Rien ne s'installe sans un clic. SYNAPSE ne voit jamais la clé de connexion : l'outil de GitHub la garde lui-même.
use std::{fs, io::{BufRead, BufReader}, path::{Path, PathBuf}, process::{Child, Command, Stdio}, sync::Mutex};
use tauri::{ipc::Channel, AppHandle, Manager, State};

pub(crate) const REPO: &str = "vguery74-netizen/SYNAPSE";
/// Une app que SYNAPSE sait mettre à jour : elle-même, PRISM et PRISM Bourse.
#[derive(Debug, PartialEq)]
struct Target { key: &'static str, name: &'static str, tag: &'static str, zip: &'static str, app: &'static str, id: &'static str, keep: &'static str }
const SYNAPSE: Target = Target { key: "synapse", name: "SYNAPSE", tag: "synapse-", zip: "SYNAPSE.zip", app: "SYNAPSE.app", id: "app.synapse.hub", keep: "version-precedente.zip" };
const PRISM: Target = Target { key: "prism", name: "PRISM", tag: "prism-", zip: "PRISM.zip", app: "PRISM.app", id: "MyFrBudget.PRISM", keep: "prism-precedente.zip" };
const BOURSE: Target = Target { key: "bourse", name: "PRISM Bourse", tag: "bourse-", zip: "PRISM-Bourse.zip", app: "PRISM Bourse.app", id: "MyFrBudget.BOURSE", keep: "bourse-precedente.zip" };
/// Les apps installées à côté de SYNAPSE.
const OTHERS: [&Target; 2] = [&PRISM, &BOURSE];
fn target(key: &str) -> Result<&'static Target, String> { [&PRISM, &BOURSE, &SYNAPSE].into_iter().find(|t| t.key == key).ok_or_else(|| "App inconnue.".into()) }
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
pub struct Release { app: &'static str, build: u64, date: String, #[serde(skip)] asset: u64, #[serde(skip)] sha256: String }

/// La version la plus récente d'une app parmi celles du dépôt : numéro, date, fichier et empreinte.
fn newest(json: &[u8], t: &Target) -> Result<Option<Release>, String> {
    let list: Vec<serde_json::Value> = serde_json::from_slice(json).map_err(|_| "Réponse de GitHub illisible.".to_string())?;
    Ok(list.iter().filter_map(|r| {
        if r["draft"] == true || r["prerelease"] == true { return None; }
        let build = r["tag_name"].as_str()?.strip_prefix(t.tag)?.parse().ok()?;
        let asset = r["assets"].as_array()?.iter().find(|a| a["name"] == t.zip)?;
        let sha256 = asset["digest"].as_str()?.strip_prefix("sha256:")?.to_string();
        Some(Release { app: t.key, build, date: r["published_at"].as_str()?.chars().take(10).collect(), asset: asset["id"].as_u64()?, sha256 })
    }).max_by_key(|r| r.build))
}

pub(crate) fn gh() -> Result<Command, String> {
    let mut cmd = Command::new(std::env::current_exe().map_err(|e| e.to_string())?.with_file_name("gh"));
    cmd.env("GH_PROMPT_DISABLED", "1").env("GH_NO_UPDATE_NOTIFIER", "1").env("NO_COLOR", "1").stdin(Stdio::null());
    Ok(cmd)
}

pub(crate) fn connected() -> bool {
    // La réponse contient la clé : elle est jetée, seul le succès compte.
    gh().map(|mut c| c.args(["auth", "token", "--hostname", "github.com"]).stdout(Stdio::null()).stderr(Stdio::null()).status().map(|s| s.success()).unwrap_or(false)).unwrap_or(false)
}

/// Ce que l'erreur de l'outil de GitHub veut dire pour l'utilisateur.
pub(crate) fn reason(error: &str) -> String {
    if error.contains("401") || error.contains("auth login") { "La connexion à GitHub n'est plus valable. Connectez-vous de nouveau." }
    else if error.contains("404") || error.contains("403") { "Le dépôt de SYNAPSE est introuvable avec ce compte GitHub." }
    else { "GitHub ne répond pas. Vérifiez la connexion à Internet." }.into()
}

/// La liste des versions du dépôt, telle que GitHub la rend.
fn releases() -> Result<Vec<u8>, String> {
    let out = gh()?.args(["api", &format!("repos/{REPO}/releases?per_page=100")]).output().map_err(|_| "L'outil de GitHub n'a pas démarré.".to_string())?;
    if out.status.success() { Ok(out.stdout) } else { Err(reason(&String::from_utf8_lossy(&out.stderr))) }
}

pub(crate) fn folder(app: &AppHandle) -> Result<PathBuf, String> { Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse")) }
fn previous(app: &AppHandle, t: &Target) -> Result<PathBuf, String> { Ok(folder(app)?.join(t.keep)) }

fn plist(bundle: &Path, key: &str) -> Option<String> {
    run("/usr/bin/plutil", &["-extract".as_ref(), key.as_ref(), "raw".as_ref(), bundle.join("Contents/Info.plist").as_ref()], "").ok()
}

/// Une app dans un dossier Applications : son emplacement et son numéro. Rien si elle n'y est pas.
/// Une autre app du même nom n'est jamais touchée.
fn find(t: &Target, folders: &[PathBuf]) -> Result<Option<(PathBuf, u64)>, String> {
    let Some(bundle) = folders.iter().map(|f| f.join(t.app)).find(|b| b.exists()) else { return Ok(None) };
    if plist(&bundle, "CFBundleIdentifier").as_deref() != Some(t.id) { return Err(format!("Une autre app s'appelle {} dans le dossier Applications. SYNAPSE n'y touche pas.", t.name)); }
    let build = plist(&bundle, "CFBundleVersion").and_then(|b| b.parse().ok()).unwrap_or(0);
    Ok(Some((bundle, build)))
}
fn applications(app: &AppHandle) -> Vec<PathBuf> { std::iter::once(PathBuf::from("/Applications")).chain(app.path().home_dir().ok().map(|h| h.join("Applications"))).collect() }

/// L'app à remplacer et son numéro actuel. Une app absente s'installe dans Applications.
fn place(app: &AppHandle, t: &Target) -> Result<(PathBuf, u64), String> {
    if *t == SYNAPSE { return Ok((installed(&std::env::current_exe().map_err(|e| e.to_string())?)?, build())); }
    Ok(find(t, &applications(app))?.unwrap_or((PathBuf::from("/Applications").join(t.app), 0)))
}

/// PRISM ou Bourse ouverte n'est jamais fermée d'office : une saisie en cours serait perdue.
fn must_be_closed(t: &Target) -> Result<(), String> {
    let open = *t != SYNAPSE && Command::new("/usr/bin/pgrep").args(["-x", t.name]).stdout(Stdio::null()).stderr(Stdio::null()).status().is_ok_and(|s| s.success());
    if open { Err(format!("{} est ouverte. Quittez-la, puis recommencez.", t.name)) } else { Ok(()) }
}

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
/// Les données de PRISM et de Bourse sont ailleurs, dans leur dossier privé : rien ici ne les lit ni ne les touche.
fn replace(t: &Target, bundle: &Path, zip: &Path, keep: &Path, work: &Path) -> Result<(), String> {
    let space = "Pas assez de place sur le disque pour la mise à jour.";
    let _ = fs::remove_dir_all(work);
    fs::create_dir_all(work).map_err(|e| e.to_string())?;
    let (new, old, saved) = (work.join("nouvelle"), work.join("ancienne.app"), work.join("ancienne.zip"));
    run("/usr/bin/ditto", &["-x".as_ref(), "-k".as_ref(), zip.as_ref(), new.as_ref()], "L'archive est abîmée. Rien n'a changé.")?;
    let new = new.join(t.app);
    run("/usr/bin/codesign", &["--verify".as_ref(), "--deep".as_ref(), "--strict".as_ref(), new.as_ref()], "L'app reçue est abîmée. Rien n'a changé.")?;
    if plist(&new, "CFBundleIdentifier").as_deref() != Some(t.id) { return Err(format!("Le fichier reçu n'est pas {}. Rien n'a changé.", t.name)); }
    let refused = "macOS refuse le remplacement. Autorisez SYNAPSE dans Réglages Système, Confidentialité et sécurité, Gestion des apps. Rien n'a changé.";
    must_be_closed(t)?;
    if !bundle.exists() {
        let done = fs::rename(&new, bundle).map_err(|_| refused.to_string());
        let _ = fs::remove_dir_all(work);
        return done;
    }
    run("/usr/bin/ditto", &["-c".as_ref(), "-k".as_ref(), "--keepParent".as_ref(), bundle.as_ref(), saved.as_ref()], space)?;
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
pub struct Installed { app: &'static str, name: &'static str, build: Option<u64>, previous: bool }
#[derive(serde::Serialize)]
pub struct Status { connected: bool, apps: Vec<Installed> }

#[tauri::command(async)]
pub fn update_status(app: AppHandle) -> Result<Status, String> {
    let one = |t: &Target, build| Ok::<_, String>(Installed { app: t.key, name: t.name, build, previous: previous(&app, t)?.exists() });
    let mut apps = vec![one(&SYNAPSE, Some(build()))?];
    for t in OTHERS { apps.push(one(t, find(t, &applications(&app)).ok().flatten().map(|p| p.1))?); }
    Ok(Status { connected: connected(), apps })
}

/// Les versions plus récentes que celles de ce Mac. SYNAPSE vient en dernier : l'installer SYNAPSE la relance.
#[tauri::command(async)]
pub fn update_check(app: AppHandle) -> Result<Vec<Release>, String> {
    let list = releases()?;
    let mut found = vec![];
    // Une app étrangère du même nom n'empêche pas les autres de se mettre à jour.
    for t in OTHERS { if let (Some(r), Ok((_, now))) = (newest(&list, t)?, place(&app, t)) { if r.build > now { found.push(r); } } }
    if let Some(r) = newest(&list, &SYNAPSE)? { if r.build > build() { found.push(r); } }
    Ok(found)
}

#[tauri::command(async)]
pub fn update_install(app: AppHandle, target: String) -> Result<(), String> {
    let t = self::target(&target)?;
    let (bundle, now) = place(&app, t)?;
    must_be_closed(t)?;
    let release = newest(&releases()?, t)?.filter(|r| r.build > now).ok_or_else(|| format!("{} est déjà à jour.", t.name))?;
    let zip = folder(&app)?.join("telechargement.zip");
    let done = (|| {
        let file = fs::File::create(&zip).map_err(|e| e.to_string())?;
        let out = gh()?.args(["api", "-H", "Accept: application/octet-stream", &format!("repos/{REPO}/releases/assets/{}", release.asset)])
            .stdout(file).stderr(Stdio::piped()).output().map_err(|e| e.to_string())?;
        if !out.status.success() { return Err(reason(&String::from_utf8_lossy(&out.stderr))); }
        let sum = run("/usr/bin/shasum", &["-a".as_ref(), "256".as_ref(), zip.as_ref()], "Le contrôle du fichier a échoué.")?;
        if sum.split_whitespace().next() != Some(release.sha256.as_str()) { return Err("Le téléchargement est incomplet. Rien n'a changé.".into()); }
        replace(t, &bundle, &zip, &previous(&app, t)?, &folder(&app)?.join("mise-a-jour"))
    })();
    let _ = fs::remove_file(&zip);
    done?;
    if *t == SYNAPSE { relaunch(&app, &bundle) } else { Ok(()) }
}

#[tauri::command(async)]
pub fn update_restore(app: AppHandle, target: String) -> Result<(), String> {
    let t = self::target(&target)?;
    let (bundle, keep) = (place(&app, t)?.0, previous(&app, t)?);
    if !keep.exists() { return Err("Aucune version précédente n'est gardée.".into()); }
    must_be_closed(t)?;
    replace(t, &bundle, &keep, &keep, &folder(&app)?.join("mise-a-jour"))?;
    if *t == SYNAPSE { relaunch(&app, &bundle) } else { Ok(()) }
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
        assert_eq!(newest(list.as_bytes(), &SYNAPSE).unwrap().unwrap(), Release { app: "synapse", build: 12, date: "2026-12-28".into(), asset: 7, sha256: "ab".into() });
        assert_eq!(newest(list.as_bytes(), &PRISM).unwrap(), None, "le fichier d'une app ne sert pas à l'autre");
        let both = format!("[{},{}]", one("synapse-114", ""), one("prism-4", "").replace("SYNAPSE.zip", "PRISM.zip"));
        assert_eq!(newest(both.as_bytes(), &PRISM).unwrap().unwrap().build, 4); assert_eq!(newest(both.as_bytes(), &SYNAPSE).unwrap().unwrap().build, 114);
        let three = format!("[{},{}]", both.trim_matches(['[', ']']), one("bourse-11", "").replace("SYNAPSE.zip", "PRISM-Bourse.zip"));
        assert_eq!(newest(three.as_bytes(), &BOURSE).unwrap().unwrap().build, 11); assert_eq!(newest(three.as_bytes(), &PRISM).unwrap().unwrap().build, 4); assert_eq!(target("bourse").unwrap().app, "PRISM Bourse.app");
        assert_eq!(newest(b"[]", &PRISM).unwrap(), None);
        assert!(newest(b"{}", &SYNAPSE).is_err()); assert!(target("autre").is_err());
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
        for t in [&SYNAPSE, &PRISM, &BOURSE] {
            let root = std::env::temp_dir().join(format!("synapse-maj-{}-{}", t.key, std::process::id()));
            let _ = fs::remove_dir_all(&root);
            let sh = |script: &str| assert!(Command::new("/bin/sh").args(["-ec", script]).current_dir(&root).status().unwrap().success());
            let app = t.app;
            let make = |place: &str, id: &str, text: &str| sh(&format!(
                "A='{place}/{app}'; mkdir -p \"$A/Contents/MacOS\"; cp /bin/echo \"$A/Contents/MacOS/essai\"; mkdir -p \"$A/Contents/Resources\"; echo {text} > \"$A/Contents/Resources/v\"; \
                 P=\"$A/Contents/Info.plist\"; plutil -create xml1 \"$P\"; plutil -insert CFBundleIdentifier -string {id} \"$P\"; plutil -insert CFBundleExecutable -string essai \"$P\"; plutil -insert CFBundleVersion -string {text} \"$P\"; \
                 codesign --force --sign - \"$A\"; ditto -c -k --keepParent \"$A\" {place}.zip"));
            fs::create_dir_all(&root).unwrap();
            make("en-place", t.id, "1"); make("neuve", t.id, "2"); make("autre", "app.autre", "3");
            let (bundle, keep, work) = (root.join("en-place").join(app), root.join("garde.zip"), root.join("travail"));
            let version = || fs::read_to_string(bundle.join("Contents/Resources/v")).unwrap().trim().to_string();
            replace(t, &bundle, &root.join("neuve.zip"), &keep, &work).unwrap();
            assert_eq!(version(), "2");
            assert!(keep.exists() && !work.exists());
            assert_eq!(find(t, &[root.join("vide"), root.join("en-place")]).unwrap(), Some((bundle.clone(), 2))); assert_eq!(find(t, &[root.join("vide")]).unwrap(), None); assert!(find(t, &[root.join("autre")]).is_err());
            replace(t, &bundle, &keep, &keep, &work).unwrap();
            assert_eq!(version(), "1");
            assert!(replace(t, &bundle, &root.join("autre.zip"), &keep, &work).unwrap_err().contains(&format!("pas {}", t.name)));
            fs::write(root.join("abime.zip"), "x").unwrap();
            assert!(replace(t, &bundle, &root.join("abime.zip"), &keep, &work).is_err());
            assert_eq!(version(), "1");
            // Première installation : rien à garder, l'app arrive à sa place.
            let fresh = root.join("vide").join(app); fs::create_dir_all(root.join("vide")).unwrap();
            replace(t, &fresh, &root.join("neuve.zip"), &root.join("rien.zip"), &work).unwrap();
            assert!(fresh.exists() && !root.join("rien.zip").exists() && !work.exists());
            let _ = fs::remove_dir_all(&root);
        }
    }
}
