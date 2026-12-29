//! Les widgets : agenda, mail, maison, actualités. L'interface ne donne que des choix ; les cibles sont contrôlées ici.
use std::process::{Command, Stdio};
use tauri::AppHandle;

const FOLDER: &str = "Maison";

fn state(output: &[u8]) -> Result<serde_json::Value, String> {
    let value: serde_json::Value = serde_json::from_slice(output).map_err(|_| "Le module Mac n'a pas répondu.".to_string())?;
    if value["state"].is_string() { Ok(value) } else { Err("Le module Mac n'a pas répondu.".into()) }
}

#[tauri::command(async)]
pub fn agenda_glance(app: AppHandle, ask: bool) -> Result<serde_json::Value, String> {
    state(&crate::module::ask(&app, "synapse-mac", if ask { &["agenda", "--demander"] } else { &["agenda"] }, ask)?)
}

#[tauri::command(async)]
pub fn mail_glance(app: AppHandle, ask: bool, open: bool) -> Result<serde_json::Value, String> {
    let mut args = vec!["mail"];
    if ask { args.push("--demander"); }
    if open { args.push("--ouvrir"); }
    state(&crate::module::ask(&app, "synapse-mac", &args, ask)?)
}

/// La liseuse branchée, lue sans rien y écrire.
#[tauri::command(async)]
pub fn kobo_glance(app: AppHandle) -> Result<serde_json::Value, String> { state(&crate::module::ask(&app, "synapse-mac", &["kobo"], true)?) }

fn scenes() -> Vec<String> {
    let Ok(out) = Command::new("/usr/bin/shortcuts").args(["list", "--folder-name", FOLDER]).stdin(Stdio::null()).stderr(Stdio::null()).output() else { return vec![] };
    if !out.status.success() { return vec![]; }
    names(&String::from_utf8_lossy(&out.stdout))
}
fn names(text: &str) -> Vec<String> { text.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('-')).take(6).map(String::from).collect() }

/// Les raccourcis rangés par l'utilisateur dans le dossier « Maison » de l'app Raccourcis.
#[tauri::command(async)]
pub fn home_scenes() -> Vec<String> { scenes() }

/// Lance un raccourci de ce dossier, et seulement de ce dossier.
#[tauri::command(async)]
pub fn home_run(name: String) -> Result<(), String> {
    if !scenes().contains(&name) { return Err(format!("« {name} » n'est plus dans le dossier {FOLDER} de Raccourcis.")); }
    let done = Command::new("/usr/bin/shortcuts").args(["run", &name]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).status();
    if done.is_ok_and(|s| s.success()) { Ok(()) } else { Err(format!("« {name} » n'a pas abouti. Essayez-le une fois dans Raccourcis.")) }
}

#[derive(Debug, PartialEq, serde::Serialize)]
pub struct Article { title: String, link: String }

/// Remplace les caractères codés que certains flux laissent dans leurs titres.
fn decode(text: &str) -> String {
    let (mut out, mut rest) = (String::new(), text);
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        rest = &rest[at..];
        let known = rest.char_indices().take(10).find(|(_, c)| *c == ';').and_then(|(end, _)| {
            let name = &rest[1..end];
            let c = match name {
                "amp" => Some('&'), "quot" => Some('"'), "apos" => Some('\''), "lt" => Some('<'), "gt" => Some('>'), "nbsp" => Some('\u{a0}'),
                n => n.strip_prefix("#x").and_then(|h| u32::from_str_radix(h, 16).ok()).or_else(|| n.strip_prefix('#').and_then(|d| d.parse().ok())).and_then(char::from_u32),
            };
            c.map(|c| (c, end + 1))
        });
        let (c, len) = known.unwrap_or(('&', 1));
        out.push(c);
        rest = &rest[len..];
    }
    out + rest
}

/// Les titres d'un flux RSS ou Atom. Seuls les liens https sont gardés.
fn articles(xml: &str) -> Result<Vec<Article>, String> {
    let options = roxmltree::ParsingOptions { allow_dtd: false, nodes_limit: 200_000, ..Default::default() };
    let doc = roxmltree::Document::parse_with_options(xml.trim_start_matches('\u{feff}').trim_start(), options).map_err(|_| "Ce flux n'est pas lisible.".to_string())?;
    Ok(doc.descendants().filter(|n| matches!(n.tag_name().name(), "item" | "entry")).filter_map(|n| {
        let child = |name: &str| n.children().find(|c| c.tag_name().name() == name && c.tag_name().namespace().is_none_or(|s| s.ends_with("Atom") || s.contains("purl.org/rss")));
        let title: String = child("title")?.descendants().filter_map(|t| t.is_text().then(|| t.text()).flatten()).collect();
        let link = child("link")?;
        let link = link.attribute("href").or(link.text())?.trim().to_string();
        let title = decode(&title).split_whitespace().collect::<Vec<_>>().join(" ");
        (!title.is_empty() && web(&link)).then(|| Article { title: title.chars().take(220).collect(), link })
    }).take(6).collect())
}

fn web(link: &str) -> bool { link.starts_with("https://") && link.len() < 2000 && !link.chars().any(|c| c.is_control() || c.is_whitespace()) }

#[derive(serde::Deserialize)]
struct Feeds { feeds: Vec<Feed> }
#[derive(serde::Deserialize)]
struct Feed { id: String, url: String }

/// Les titres d'un sujet. L'adresse vient de config.json, jamais de l'interface.
#[tauri::command(async)]
pub fn news(app: AppHandle, id: String) -> Result<Vec<Article>, String> {
    let text = crate::store::load(&crate::config_path(&app)?)?.0.ok_or("Aucune source enregistrée.")?;
    let feeds: Feeds = serde_json::from_str(&text).map_err(|_| "Aucune source enregistrée.".to_string())?;
    let feed = feeds.feeds.into_iter().find(|f| f.id == id).ok_or("Source inconnue.")?;
    if !web(&feed.url) { return Err("L'adresse du flux doit commencer par https://.".into()); }
    let out = Command::new("/usr/bin/curl").args(["-fsSL", "--compressed", "--proto", "=https", "--proto-redir", "=https", "--max-time", "12", "--max-filesize", "4000000", "-A", "Mozilla/5.0 (Macintosh) SYNAPSE", "--", &feed.url])
        .stdin(Stdio::null()).output().map_err(|e| e.to_string())?;
    if !out.status.success() { return Err("Ce média ne répond pas.".into()); }
    let found = articles(&String::from_utf8_lossy(&out.stdout))?;
    if found.is_empty() { Err("Ce flux ne contient aucun titre.".into()) } else { Ok(found) }
}

fn open(args: &[&str]) -> Result<(), String> {
    if Command::new("/usr/bin/open").args(args).stderr(Stdio::null()).status().is_ok_and(|s| s.success()) { Ok(()) } else { Err("Ouverture impossible.".into()) }
}

#[tauri::command(async)]
pub fn open_article(link: String) -> Result<(), String> { if web(&link) { open(&[&link]) } else { Err("Adresse non valable.".into()) } }

/// L'adresse d'un mail dans Mail : son identifiant, entièrement codé.
fn message(id: &str) -> String {
    let id = id.trim().trim_start_matches('<').trim_end_matches('>');
    "message://%3C".to_string() + &id.bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("%{b:02X}") }).collect::<String>() + "%3E"
}
#[tauri::command(async)]
pub fn open_mail(id: String) -> Result<(), String> { if id.trim().is_empty() || id.len() > 1000 { Err("Mail introuvable.".into()) } else { open(&[&message(&id)]) } }

/// Ouvre l'app d'un widget.
#[tauri::command(async)]
pub fn open_widget(app: AppHandle, widget: String) -> Result<(), String> {
    match widget.as_str() {
        "budget" => open(&["-a", "PRISM"]).map_err(|_| "PRISM est introuvable sur ce Mac.".into()),
        "bourse" => open(&["-a", "PRISM Bourse"]).map_err(|_| "PRISM Bourse est introuvable sur ce Mac.".into()),
        "kobo" => crate::kobo::open(&app),
        "agenda" => open(&["-b", "com.apple.iCal"]),
        "mail" | "colis" => open(&["-b", "com.apple.mail"]),
        "maison" => open(&["-b", "com.apple.Home"]),
        "raccourcis" => open(&["-b", "com.apple.shortcuts"]),
        _ => Err("Widget inconnu.".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn feeds() {
        let rss = r#"<?xml version="1.0" encoding="UTF-8"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>Média</title><link>https://a.fr</link>
          <item><media:title>non</media:title><title><![CDATA[L&#8217;essai &amp; la  suite]]></title><link>https://a.fr/1</link></item>
          <item><title>Piège</title><link>javascript:alert(1)</link></item><item><title>Sans lien</title></item></channel></rss>"#;
        assert_eq!(articles(rss).unwrap(), [Article { title: "L’essai & la suite".into(), link: "https://a.fr/1".into() }]);
        let atom = r#"<feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Un</title><link href="https://b.fr/1"/></entry></feed>"#;
        assert_eq!(articles(atom).unwrap()[0].link, "https://b.fr/1");
        assert!(articles("<html").is_err());
        assert!(articles(r#"<!DOCTYPE x [<!ENTITY a "b">]><rss>&a;</rss>"#).is_err());
        assert_eq!(decode("a & b &inconnu; é&"), "a & b &inconnu; é&");
    }

    #[test]
    fn links_and_answers() {
        for bad in ["http://a.fr", "file:///x", "https://a.fr/ b", "-a", ""] { assert!(!web(bad)); }
        assert_eq!(message("<a+b/c@x.fr>"), "message://%3Ca%2Bb%2Fc%40x%2Efr%3E");
        assert_eq!(names("Je pars\n\n  Soirée \n-x\n"), ["Je pars", "Soirée"]);
        assert!(state(br#"{"state":"ask"}"#).is_ok()); assert!(state(b"{}").is_err()); assert!(state(b"").is_err());
    }
}
