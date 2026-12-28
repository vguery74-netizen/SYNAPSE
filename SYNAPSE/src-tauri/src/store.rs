//! config.json : lecture, écriture et contrôle des cibles.
use serde::Deserialize;
use std::{fs, io::Write, path::{Path, PathBuf}};

#[derive(Deserialize, Debug, Clone, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Kind { App, Url, Script,
    /// Un outil livré dans SYNAPSE.
    Module }

#[derive(Deserialize, Debug, Clone)]
pub struct Tool {
    pub id: String,
    pub name: String,
    #[serde(rename = "type")]
    pub kind: Kind,
    pub target: String,
}

#[derive(Deserialize)]
struct Tools { tools: Vec<Tool> }

/// Ce qu'on demande au Mac d'exécuter : un programme et ses arguments, jamais une ligne de commande.
#[derive(Debug, PartialEq)]
pub struct Launch { pub program: &'static str, pub args: Vec<String> }

pub fn find(text: &str, id: &str) -> Result<Tool, String> {
    let all: Tools = serde_json::from_str(text).map_err(|_| "config.json est illisible".to_string())?;
    all.tools.into_iter().find(|t| t.id == id).ok_or_else(|| "Outil inconnu".to_string())
}

pub fn plan(tool: &Tool, home: &Path) -> Result<Launch, String> {
    let target = tool.target.trim();
    if target.is_empty() || target.contains('\0') { return Err(format!("{} : cible vide", tool.name)); }
    match tool.kind {
        Kind::App => {
            if target.starts_with('-') { return Err(format!("{} : nom d'app non valable", tool.name)); }
            Ok(Launch { program: "/usr/bin/open", args: vec!["-a".into(), target.into()] })
        }
        Kind::Url => {
            let low = target.to_ascii_lowercase();
            if !(low.starts_with("https://") || low.starts_with("http://")) { return Err(format!("{} : adresse web non valable", tool.name)); }
            Ok(Launch { program: "/usr/bin/open", args: vec![target.into()] })
        }
        Kind::Module => Err(format!("{} : outil inconnu", tool.name)),
        Kind::Script => {
            let path = match target.strip_prefix("~/") { Some(rest) => home.join(rest), None => PathBuf::from(target) };
            if !path.is_absolute() { return Err(format!("{} : chemin de script non valable", tool.name)); }
            if !path.is_file() { return Err(format!("{} : script introuvable", tool.name)); }
            let program = match path.extension().and_then(|e| e.to_str()).map(|e| e.to_ascii_lowercase()).as_deref() {
                Some("sh" | "zsh" | "command") => "/bin/zsh",
                Some("scpt" | "applescript") => "/usr/bin/osascript",
                _ => return Err(format!("{} : type de script non pris en charge", tool.name)),
            };
            Ok(Launch { program, args: vec![path.to_string_lossy().into_owned()] })
        }
    }
}

/// Le texte du fichier s'il est lisible. Un fichier abîmé est mis de côté, jamais écrasé.
pub fn load(path: &Path) -> Result<(Option<String>, Option<String>), String> {
    if !path.exists() { return Ok((None, None)); }
    let text = fs::read_to_string(path).map_err(|e| format!("Lecture de config.json impossible : {e}"))?;
    if serde_json::from_str::<serde_json::Value>(&text).is_ok() { return Ok((Some(text), None)); }
    let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    fs::rename(path, path.with_file_name(format!("config-illisible-{stamp}.json"))).map_err(|e| e.to_string())?;
    Ok((None, Some("Réglages illisibles : une copie est gardée, SYNAPSE repart de zéro".into())))
}

/// Écriture en deux temps : une coupure ne laisse jamais un fichier à moitié écrit.
pub fn save(path: &Path, text: &str) -> Result<(), String> {
    if text.len() > 2_000_000 { return Err("Réglages trop volumineux".into()); }
    serde_json::from_str::<Tools>(text).map_err(|_| "Réglages non valables".to_string())?;
    let dir = path.parent().ok_or("Dossier introuvable")?;
    let run = || -> std::io::Result<()> {
        fs::create_dir_all(dir)?;
        let tmp = path.with_extension("tmp");
        let mut file = fs::File::create(&tmp)?;
        #[cfg(unix)]
        { use std::os::unix::fs::PermissionsExt; file.set_permissions(fs::Permissions::from_mode(0o600))?; }
        file.write_all(text.as_bytes())?;
        file.sync_all()?;
        fs::rename(tmp, path)
    };
    run().map_err(|e| format!("Écriture impossible : {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn tool(kind: Kind, target: &str) -> Tool { Tool { id: "x".into(), name: "X".into(), kind, target: target.into() } }
    fn dir(name: &str) -> PathBuf { let d = std::env::temp_dir().join(format!("synapse-{name}-{}", std::process::id())); let _ = fs::remove_dir_all(&d); fs::create_dir_all(&d).unwrap(); d }

    #[test]
    fn apps_and_urls() {
        let h = Path::new("/Users/x");
        assert_eq!(plan(&tool(Kind::App, "Visual Studio Code; rm -rf ~"), h).unwrap().args, ["-a", "Visual Studio Code; rm -rf ~"]);
        assert!(plan(&tool(Kind::App, "-b com.x"), h).is_err());
        assert!(plan(&tool(Kind::Url, "https://claude.ai"), h).is_ok());
        for bad in ["file:///etc/passwd", "javascript:1", "ssh://x", ""] { assert!(plan(&tool(Kind::Url, bad), h).is_err()); }
    }
    #[test]
    fn scripts() {
        let d = dir("scripts");
        fs::write(d.join("a.sh"), "").unwrap(); fs::write(d.join("a.scpt"), "").unwrap(); fs::write(d.join("a.txt"), "").unwrap();
        assert_eq!(plan(&tool(Kind::Script, "~/a.sh"), &d).unwrap().program, "/bin/zsh");
        assert_eq!(plan(&tool(Kind::Script, "~/a.scpt"), &d).unwrap().program, "/usr/bin/osascript");
        for bad in ["~/a.txt", "~/absent.sh", "a.sh", "echo 1"] { assert!(plan(&tool(Kind::Script, bad), &d).is_err()); }
    }
    #[test]
    fn save_load_and_broken_file() {
        let d = dir("store"); let p = d.join("sub/config.json");
        assert_eq!(load(&p).unwrap(), (None, None));
        let ok = r#"{"tools":[{"id":"a","name":"A","type":"app","target":"Mail","lobeId":"comms"}]}"#;
        save(&p, ok).unwrap();
        assert_eq!(load(&p).unwrap().0.unwrap(), ok);
        assert_eq!(find(ok, "a").unwrap().kind, Kind::App); assert!(find(ok, "b").is_err());
        assert!(save(&p, "{").is_err()); assert_eq!(load(&p).unwrap().0.unwrap(), ok);
        fs::write(&p, "{abîmé").unwrap();
        assert!(load(&p).unwrap().1.is_some()); assert!(!p.exists());
        assert_eq!(fs::read_dir(p.parent().unwrap()).unwrap().count(), 1);
    }
}
