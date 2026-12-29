//! L'identité stable de SYNAPSE et de PRISM : un certificat personnel, créé une fois, avec lequel GitHub signe chaque version.
//! macOS reconnaît alors l'app d'une version à l'autre et garde ses autorisations (Calendrier, données de PRISM…).
//! Le certificat naît sur ce Mac et part chiffré dans les secrets du dépôt : personne ne peut l'y relire. Aucune copie ne reste ici.
use crate::update::{connected, folder, gh, reason, REPO};
use std::{fs, io::Write, path::Path, process::{Command, Stdio}};
use tauri::AppHandle;

const SECRETS: [&str; 2] = ["SIGNATURE_P12", "SIGNATURE_MDP"];

fn openssl(dir: &Path, args: &[&str]) -> Result<Vec<u8>, String> {
    let out = Command::new("/usr/bin/openssl").args(args).current_dir(dir).stdin(Stdio::null()).stderr(Stdio::null()).output().map_err(|e| e.to_string())?;
    if out.status.success() { Ok(out.stdout) } else { Err("Le certificat n'a pas pu être créé sur ce Mac.".into()) }
}

/// Crée le certificat dans `dir` et rend le paquet et son mot de passe, prêts à envoyer.
fn make(dir: &Path) -> Result<[String; 2], String> {
    fs::write(dir.join("c.cnf"), include_str!("../../../outils/certificat.cnf")).map_err(|e| e.to_string())?;
    let word = String::from_utf8_lossy(&openssl(dir, &["rand", "-hex", "24"])?).trim().to_string();
    fs::write(dir.join("mdp"), &word).map_err(|e| e.to_string())?;
    openssl(dir, &["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "7300", "-config", "c.cnf", "-keyout", "c.key", "-out", "c.pem"])?;
    openssl(dir, &["pkcs12", "-export", "-inkey", "c.key", "-in", "c.pem", "-name", "SYNAPSE", "-out", "c.p12", "-passout", "file:mdp"])?;
    let pack = String::from_utf8_lossy(&openssl(dir, &["base64", "-A", "-in", "c.p12"])?).trim().to_string();
    if pack.len() < 1000 { return Err("Le certificat n'a pas pu être créé sur ce Mac.".into()); }
    Ok([pack, word])
}

/// L'app en cours porte-t-elle déjà cette identité ?
fn stable() -> bool {
    std::env::current_exe().ok().and_then(|exe| Command::new("/usr/bin/codesign").args(["-d", "-r-"]).arg(exe).output().ok()).is_some_and(|o| [o.stdout, o.stderr].iter().any(|t| String::from_utf8_lossy(t).contains("certificate leaf")))
}

#[derive(serde::Serialize)]
pub struct Identity { stable: bool, prepared: bool }
#[tauri::command(async)]
pub fn identity_status(app: AppHandle) -> Result<Identity, String> { Ok(Identity { stable: stable(), prepared: folder(&app)?.join("identite-creee").exists() }) }

#[tauri::command(async)]
pub fn identity_create(app: AppHandle) -> Result<(), String> {
    if !connected() { return Err("Connectez d'abord GitHub, juste au-dessus.".into()); }
    let home = folder(&app)?; fs::create_dir_all(&home).map_err(|e| e.to_string())?;
    let list = gh()?.args(["secret", "list", "-R", REPO]).output().map_err(|e| e.to_string())?;
    if !list.status.success() { return Err(reason(&String::from_utf8_lossy(&list.stderr))); }
    // Un deuxième certificat changerait l'identité, donc ferait perdre les autorisations.
    if SECRETS.iter().all(|s| String::from_utf8_lossy(&list.stdout).contains(s)) { return fs::write(home.join("identite-creee"), "").map_err(|e| e.to_string()); }
    let dir = home.join(format!("certificat-{}", std::process::id()));
    fs::create_dir(&dir).map_err(|e| e.to_string())?;
    #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).map_err(|e| e.to_string())?; }
    let made = make(&dir);
    let _ = fs::remove_dir_all(&dir);
    for (name, value) in SECRETS.iter().zip(made?) {
        // La valeur passe par l'entrée du programme, jamais par sa ligne de commande.
        let mut child = gh()?.args(["secret", "set", name, "-R", REPO]).stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::piped()).spawn().map_err(|e| e.to_string())?;
        if let Some(mut input) = child.stdin.take() { input.write_all(value.as_bytes()).map_err(|e| e.to_string())?; }
        let out = child.wait_with_output().map_err(|e| e.to_string())?;
        if !out.status.success() { return Err(reason(&String::from_utf8_lossy(&out.stderr))); }
    }
    fs::write(home.join("identite-creee"), "").map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    /// Sur un Mac : le certificat fait par SYNAPSE signe deux apps différentes d'une même identité, avec le script de GitHub.
    #[cfg(target_os = "macos")]
    #[test]
    fn the_certificate_signs() {
        use super::*;
        let dir = std::env::temp_dir().join(format!("synapse-identite-{}", std::process::id())); let _ = fs::remove_dir_all(&dir); fs::create_dir_all(&dir).unwrap();
        let [pack, word] = make(&dir).unwrap();
        let mut seen = vec![];
        for v in ["1", "2"] {
            let app = dir.join(v).join("Essai.app"); fs::create_dir_all(app.join("Contents/MacOS")).unwrap(); fs::copy("/bin/echo", app.join("Contents/MacOS/essai")).unwrap();
            fs::write(app.join("Contents/Info.plist"), format!("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>app.essai</string><key>CFBundleExecutable</key><string>essai</string><key>CFBundleVersion</key><string>{v}</string></dict></plist>")).unwrap();
            let out = Command::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../../outils/signer.sh")).arg(&app).env("SIGNATURE_P12", &pack).env("SIGNATURE_MDP", &word).output().unwrap();
            assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
            let r = Command::new("/usr/bin/codesign").args(["-d", "-r-"]).arg(&app).output().unwrap(); let text = String::from_utf8_lossy(&r.stdout).into_owned() + &String::from_utf8_lossy(&r.stderr);
            seen.push(text.lines().find(|l| l.contains("designated")).unwrap().to_string());
        }
        assert_eq!(seen[0], seen[1]); assert!(seen[0].contains("certificate leaf")); let _ = fs::remove_dir_all(&dir);
    }
}
