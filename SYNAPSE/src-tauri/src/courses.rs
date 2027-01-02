//! Courses : les tickets de caisse de Courses U, rangés dans le dossier des factures et lus ligne par ligne.
//! Des règles fixes, sans IA. L'utilisateur se connecte et télécharge lui-même ; SYNAPSE ne voit pas son mot de passe et ne clique sur rien.
use crate::{admin::{folder, iso_day, read_choice, store_file}, colis::{now, save}};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, fs, path::{Path, PathBuf}, process::{Command, Stdio}, sync::{atomic::{AtomicU64, Ordering}, LazyLock, Mutex}};
use tauri::{webview::{DownloadEvent, NewWindowResponse}, AppHandle, Emitter, Manager, Url, WebviewUrl, WebviewWindowBuilder, WindowEvent};

pub const WINDOW: &str = "courses";
const SITE: &str = "https://www.coursesu.com/espace-client?ec-page=e-tickets";
/// Les cookies du site, à part de ceux de SYNAPSE : « Me déconnecter » les efface tous.
const SESSION: [u8; 16] = *b"synapse-courses1";
/// À augmenter quand la lecture change : les tickets déjà rangés sont alors relus.
const PARSER: u32 = 1;
static LOCK: Mutex<()> = Mutex::new(());
macro_rules! re { ($name:ident, $text:expr) => { static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($text).unwrap()); }; }

/// Un article. Les montants sont en centimes. `kg` : vendu au poids, `qty` est alors un poids et `unit` un prix au kilo.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Line { aisle: String, label: String, qty: f64, kg: bool, unit: i64, total: i64, #[serde(default)] off: i64 }
/// `gap` : total du ticket moins la somme des lignes lues. Zéro quand tout a été compris.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct Ticket { id: String, store: String, date: String, time: String, total: i64, gap: i64, lines: Vec<Line>, #[serde(default)] file: String, #[serde(default)] parser: u32, #[serde(default)] hidden: bool,
    /// Lignes corrigées à la main : une nouvelle lecture du PDF ne les remplace pas.
    #[serde(default)] edited: bool }
/// Ce que l'utilisateur corrige pour un article : son nom, sa contenance (`n` kilos, litres ou pièces) et son rayon.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Fix { #[serde(default)] name: String, #[serde(default)] n: f64, #[serde(default)] unit: String, #[serde(default)] aisle: String }
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
#[serde(default)]
struct Store { tickets: Vec<Ticket>, fixes: BTreeMap<String, Fix>, failed: Vec<(String, u32)> }

// --- Lire un ticket ---

fn cents(text: &str) -> i64 { text.chars().filter(|c| c.is_ascii_digit() || *c == '-').collect::<String>().parse().unwrap_or(0) }

/// Le texte d'un ticket, ligne par ligne. Rien si ce n'est pas un ticket de caisse U.
fn ticket(text: &str) -> Option<Ticket> {
    re!(ITEM, r"^(.+?) (-? ?\d+,\d{2}) ?€(?: \d{1,2})?(?: ?[A-Z*])?$");
    re!(DETAIL, r"(?i)^(\d+(?:,\d+)?) ?(kg)? ?[x*] ?(\d+,\d{2}) ?(?:EUR|€) ?(/ ?kg)?");
    re!(TOTAL, r"^TOTAL \[\d+\] Articles? (-?\d+,\d{2}) ?€"); re!(END, r"^(Nombre de lignes|-{5,}|SOUS-TOTAL)");
    re!(STAMP, r"^(\d{2})/(\d{2})/(\d{2}) (\d{2}:\d{2}):\d{2} (\d+) (\d+) (\d+) (\d+)$");
    re!(OFF, r"(?i)remise|reduc|réduc|promo|avantage|offert|bon d'achat|coupon|immediat|immédiat");
    let lines: Vec<String> = text.lines().map(|l| l.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|l| !l.is_empty()).collect();
    let start = lines.iter().position(|l| l.starts_with("*** VENTE"))?;
    let total = lines.iter().find_map(|l| TOTAL.captures(l)).map(|c| cents(&c[1]))?;
    let s = lines.iter().rev().find_map(|l| STAMP.captures(l))?;
    let date = format!("20{}-{}-{}", &s[3], &s[2], &s[1]);
    let (mut aisle, mut items): (String, Vec<Line>) = (String::new(), vec![]);
    for l in &lines[start + 1..] {
        if END.is_match(l) || TOTAL.is_match(l) { break; }
        if let Some(c) = ITEM.captures(l) {
            let (label, amount) = (c[1].to_string(), cents(&c[2]));
            // Une remise suit l'article qu'elle concerne. Une ligne négative sans ce mot (consigne, retour) reste une ligne.
            if amount < 0 && OFF.is_match(&label) { if let Some(last) = items.last_mut() { last.off += amount; continue; } }
            items.push(Line { aisle: aisle.clone(), label, qty: 1.0, kg: false, unit: amount, total: amount, off: 0 });
        } else if let Some(c) = DETAIL.captures(l) {
            let Some(last) = items.last_mut() else { continue };
            last.qty = c[1].replace(',', ".").parse().unwrap_or(1.0); last.unit = cents(&c[3]);
            last.kg = c.get(2).is_some() || c.get(4).is_some() || c[1].contains(',');
        } else { aisle = l.clone(); }
    }
    if items.is_empty() { return None; }
    let gap = total - items.iter().map(|i| i.total + i.off).sum::<i64>();
    Some(Ticket { id: format!("{}-{date}-{}-{}", &s[5], &s[6], &s[8]), store: lines[0].chars().take(40).collect(), date, time: s[4].to_string(), total, gap, lines: items, file: String::new(), parser: PARSER, hidden: false, edited: false })
}

/// Le texte d'un PDF, rendu par le module Mac. Rien n'est gardé hors du dossier des factures.
fn read_pdf(app: &AppHandle, bytes: &[u8]) -> Result<Ticket, String> {
    if !bytes.starts_with(b"%PDF") || bytes.len() > 20_000_000 { return Err("Ce fichier n'est pas un ticket en PDF.".into()); }
    let draft = draft(app)?;
    fs::write(&draft, bytes).map_err(|e| format!("Le ticket n'a pas pu être lu : {e}"))?;
    let out = crate::module::ask(app, "synapse-mac", &["ticket", &draft.to_string_lossy()], false);
    let _ = fs::remove_file(&draft);
    let answer: serde_json::Value = serde_json::from_slice(&out?).map_err(|_| "Le ticket n'a pas pu être lu.".to_string())?;
    ticket(answer["text"].as_str().unwrap_or_default()).ok_or_else(|| "Ce PDF n'est pas un ticket de caisse U lisible.".into())
}

// --- Le fichier et le dossier ---

fn home(app: &AppHandle) -> Result<PathBuf, String> { Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse")) }
fn path(app: &AppHandle) -> Result<PathBuf, String> { Ok(home(app)?.join("courses.json")) }
fn draft(app: &AppHandle) -> Result<PathBuf, String> {
    static N: AtomicU64 = AtomicU64::new(0);
    let dir = home(app)?; fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir.join(format!("ticket-{}-{}.pdf", std::process::id(), N.fetch_add(1, Ordering::Relaxed))))
}
/// Un fichier illisible est mis de côté. Les tickets se relisent dans le dossier.
fn load(file: &Path) -> Store {
    let Ok(text) = fs::read_to_string(file) else { return Store::default() };
    serde_json::from_str(&text).unwrap_or_else(|_| { let _ = fs::rename(file, file.with_file_name(format!("courses-illisible-{}.json", now()))); Store::default() })
}
fn change<T>(file: &PathBuf, work: impl FnOnce(&mut Store) -> T) -> Result<T, String> {
    let _one = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut store = load(file); let out = work(&mut store); save(file, &store)?; Ok(out)
}
/// Le sous-dossier « Courses » du dossier des factures.
fn shelf(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = folder(app).ok_or("Choisissez d'abord le dossier de vos factures.")?.join("Courses");
    crate::module::patient(app, true, || fs::create_dir_all(&dir)).map_err(|_| "Le dossier des factures n'est pas accessible. Choisissez-le de nouveau.".to_string())?;
    Ok(dir)
}

impl Store {
    /// Ajoute un ticket, ou remplace sa lecture. Rend faux s'il était déjà là.
    fn put(&mut self, mut t: Ticket) -> bool {
        let old = self.tickets.iter().position(|x| x.id == t.id);
        if let Some(i) = old {
            let known = &self.tickets[i];
            if known.edited { t = Ticket { file: t.file, parser: t.parser, ..known.clone() }; } else { t.hidden = known.hidden; }
            self.tickets[i] = t;
        } else { self.tickets.push(t); }
        self.tickets.sort_by(|a, b| (&b.date, &b.time).cmp(&(&a.date, &a.time)));
        old.is_none()
    }
    fn edit(&mut self, id: &str, lines: Vec<Line>) -> Result<(), String> {
        let t = self.tickets.iter_mut().find(|t| t.id == id).ok_or("Ce ticket n'est plus dans la liste.")?;
        t.gap = t.total - lines.iter().map(|l| l.total + l.off).sum::<i64>(); t.lines = lines; t.edited = true; Ok(())
    }
    /// Les PDF du dossier qui restent à lire : inconnus, ou lus par une version plus ancienne.
    fn unread(&self, names: Vec<String>) -> Vec<String> {
        names.into_iter().filter(|n| !self.tickets.iter().any(|t| &t.file == n && t.parser == PARSER) && !self.failed.iter().any(|f| &f.0 == n && f.1 == PARSER)).collect()
    }
}

/// Lit et range un ticket. Le site refabrique le PDF à chaque téléchargement : c'est le numéro de caisse qui évite les doublons.
fn add(app: &AppHandle, bytes: &[u8]) -> Result<(Ticket, bool), String> {
    let mut t = read_pdf(app, bytes)?;
    let dir = shelf(app)?;
    static ONE: Mutex<()> = Mutex::new(());
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let file = path(app)?;
    if let Some(known) = load(&file).tickets.into_iter().find(|x| x.id == t.id && dir.join(&x.file).exists()) {
        if known.hidden { change(&file, |s| for x in &mut s.tickets { if x.id == known.id { x.hidden = false; } })?; }
        return Ok((known, false));
    }
    let name = format!("{} Courses U {},{:02} EUR.pdf", t.date, t.total / 100, t.total.abs() % 100);
    t.file = crate::module::patient(app, true, || store_file(&dir, &name, bytes))?;
    let kept = t.clone();
    Ok((kept, change(&file, |s| s.put(t))?))
}

/// Lit les PDF du dossier qui ne l'ont pas encore été : déposés à la main, ou à relire.
fn sync(app: &AppHandle) -> Result<(), String> {
    let (file, dir) = (path(app)?, shelf(app)?);
    let names = crate::module::patient(app, true, || fs::read_dir(&dir).map(|d| d.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).filter(|n| !n.starts_with('.') && n.to_lowercase().ends_with(".pdf")).collect::<Vec<_>>())).map_err(|_| "Le dossier des factures n'est pas accessible. Choisissez-le de nouveau.".to_string())?;
    for name in load(&file).unread(names).into_iter().take(1000) {
        // Un fichier resté dans iCloud et non rendu sera retenté au prochain passage.
        let Ok(bytes) = fs::read(dir.join(&name)) else { continue };
        let read = read_pdf(app, &bytes);
        change(&file, |s| match read {
            // Le même ticket sous deux noms : le premier fichier reste la référence.
            Ok(mut t) => if s.tickets.iter().any(|x| x.id == t.id && x.file != name && dir.join(&x.file).exists()) { s.failed.push((name, PARSER)); } else { t.file = name; s.put(t); },
            Err(_) => { s.failed.retain(|f| f.0 != name); s.failed.push((name, PARSER)); }
        })?;
    }
    Ok(())
}

// --- Les commandes ---

#[tauri::command(async)]
pub fn courses_state(app: AppHandle) -> Result<serde_json::Value, String> {
    let chosen = folder(&app);
    let notice = if chosen.is_some() { sync(&app).err() } else { None };
    let s = load(&path(&app)?);
    Ok(serde_json::json!({ "folder": chosen.and_then(|f| f.file_name().map(|n| n.to_string_lossy().into_owned())), "tickets": s.tickets, "fixes": s.fixes, "notice": notice }))
}

#[derive(Default, Serialize)]
pub struct Added { added: usize, known: usize, failed: Vec<String> }
/// Ajoute des tickets déjà téléchargés. Les originaux restent où ils sont.
#[tauri::command(async)]
pub fn courses_add(app: AppHandle) -> Result<Added, String> {
    shelf(&app)?;
    let script = "set found to choose file with prompt \"Vos tickets Courses U\" of type {\"pdf\"} with multiple selections allowed\nset out to \"\"\nrepeat with f in found\nset out to out & POSIX path of f & linefeed\nend repeat\nout";
    let mut done = Added::default();
    for p in read_choice(&app, script).unwrap_or_default().lines().filter(|l| !l.is_empty()).map(PathBuf::from) {
        let big = fs::metadata(&p).is_ok_and(|m| m.len() > 20_000_000);
        match if big { Err("trop gros".to_string()) } else { fs::read(&p).map_err(|e| e.to_string()).and_then(|b| add(&app, &b)) } {
            Ok((_, true)) => done.added += 1, Ok(_) => done.known += 1,
            Err(_) => done.failed.push(p.file_name().unwrap_or_default().to_string_lossy().into_owned()),
        }
    }
    Ok(done)
}

/// Enregistre le nom, la contenance ou le rayon d'un article. Sans correction, l'article reprend la lecture du ticket.
#[tauri::command(async)]
pub fn courses_fix(app: AppHandle, label: String, fix: Option<Fix>) -> Result<(), String> {
    if let Some(f) = &fix { if !f.n.is_finite() || f.n < 0.0 || f.n > 1000.0 || !["", "kg", "L", "pièce"].contains(&f.unit.as_str()) || f.name.chars().count() > 80 || f.aisle.chars().count() > 60 { return Err("Cette correction n'est pas lisible.".into()); } }
    change(&path(&app)?, |s| { match fix { Some(f) => s.fixes.insert(label, f), None => s.fixes.remove(&label) }; })
}
fn sound(l: &Line) -> bool {
    let money = |n: i64| n.abs() <= 10_000_000;
    !l.label.trim().is_empty() && l.label.chars().count() <= 120 && l.aisle.chars().count() <= 60 && l.qty.is_finite() && l.qty > 0.0 && l.qty <= 10_000.0 && money(l.unit) && money(l.total) && money(l.off) && l.off <= 0
}
/// Remplace les lignes d'un ticket par celles que l'utilisateur a corrigées. Le PDF n'est pas modifié.
#[tauri::command(async)]
pub fn courses_edit(app: AppHandle, id: String, lines: Vec<Line>) -> Result<(), String> {
    if lines.is_empty() || lines.len() > 500 || !lines.iter().all(sound) { return Err("Cette ligne est incomplète ou illisible.".into()); }
    change(&path(&app)?, |s| s.edit(&id, lines))?
}
/// Oublie les corrections de lignes d'un ticket : son PDF est relu.
#[tauri::command(async)]
pub fn courses_reread(app: AppHandle, id: String) -> Result<(), String> {
    let file = path(&app)?;
    let old = load(&file).tickets.into_iter().find(|t| t.id == id).ok_or("Ce ticket n'est plus dans la liste.")?;
    let fresh = read_pdf(&app, &fs::read(shelf(&app)?.join(&old.file)).map_err(|_| "Ce ticket n'est plus dans le dossier.".to_string())?)?;
    if fresh.id != id { return Err("Le PDF rangé n'est plus celui de ce ticket.".into()); }
    change(&file, |s| for t in &mut s.tickets { if t.id == id { *t = Ticket { file: t.file.clone(), hidden: t.hidden, ..fresh.clone() }; } })
}
/// Sort un ticket des calculs, ou l'y remet. Le PDF reste dans le dossier.
#[tauri::command(async)]
pub fn courses_hide(app: AppHandle, id: String, hidden: bool) -> Result<(), String> { change(&path(&app)?, |s| for t in &mut s.tickets { if t.id == id { t.hidden = hidden; } }) }
#[tauri::command(async)]
pub fn courses_show(app: AppHandle, id: String) -> Result<(), String> {
    let t = load(&path(&app)?).tickets.into_iter().find(|t| t.id == id).ok_or("Ce ticket n'est plus dans la liste.")?;
    if Command::new("/usr/bin/open").arg(shelf(&app)?.join(&t.file)).stderr(Stdio::null()).status().is_ok_and(|s| s.success()) { Ok(()) } else { Err("Ce ticket n'est plus dans le dossier.".into()) }
}

// --- La fenêtre Courses U ---

/// La page de départ. Pendant un essai automatique seulement, une page locale la remplace.
fn start() -> (Url, bool) {
    let trial = std::env::var("SYNAPSE_ESSAI_COURSES").ok().and_then(|u| Url::parse(&u).ok()).filter(|u| u.host_str() == Some("127.0.0.1"));
    let on = trial.is_some(); (trial.unwrap_or_else(|| Url::parse(SITE).unwrap()), on)
}
fn allowed(url: &Url, trial: bool) -> bool { matches!(url.scheme(), "https" | "about" | "blob") || (trial && url.host_str() == Some("127.0.0.1")) }

/// Ce que devient un fichier téléchargé dans la fenêtre. Le titre le dit, et l'écran Courses se relit.
fn arrived(app: &AppHandle, draft: &Path) {
    let read = fs::read(draft).map_err(|_| "Le téléchargement n'a pas abouti.".to_string()).and_then(|b| add(app, &b));
    let _ = fs::remove_file(draft);
    let text = match &read {
        Ok((t, true)) if t.gap != 0 => format!("Ticket du {} rangé, à vérifier", iso_day(&t.date)),
        Ok((t, true)) => format!("Ticket du {} rangé", iso_day(&t.date)),
        Ok((t, false)) => format!("Ticket du {} déjà rangé", iso_day(&t.date)),
        Err(e) => e.clone(),
    };
    if std::env::var_os("SYNAPSE_ESSAI_COURSES").is_some() { eprintln!("COURSES {text}"); }
    if let Some(w) = app.get_webview_window(WINDOW) { let _ = w.set_title(&format!("{text} · Courses U")); }
    let _ = app.emit_to("main", "courses", ());
}

pub fn open(app: &AppHandle) -> Result<(), String> {
    shelf(app)?;
    static ONE: Mutex<()> = Mutex::new(());
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(w) = app.get_webview_window(WINDOW) { let _ = w.unminimize(); let _ = w.show(); let _ = w.set_focus(); return Ok(()); }
    let (url, trial) = start();
    crate::in_dock(app, true);
    let (width, height) = app.primary_monitor().ok().flatten().map(|m| m.size().to_logical::<f64>(m.scale_factor())).map_or((1180.0, 820.0), |s| ((s.width * 0.9).min(1180.0), (s.height * 0.84).min(900.0)));
    let (drafts, handle): (Mutex<Vec<(String, PathBuf)>>, AppHandle) = (Mutex::new(vec![]), app.clone());
    let builder = WebviewWindowBuilder::new(app, WINDOW, WebviewUrl::External(url)).title("Téléchargez un ticket : il sera rangé tout seul · Courses U").inner_size(width, height).min_inner_size(480.0, 480.0).center()
        .on_navigation(move |url| allowed(url, trial))
        .on_new_window(|url, _| { if url.scheme() == "https" { let _ = Command::new("/usr/bin/open").arg(url.as_str()).status(); } NewWindowResponse::Deny })
        .on_download(move |_, event| {
            let mut list = drafts.lock().unwrap_or_else(|e| e.into_inner());
            match event {
                DownloadEvent::Requested { url, destination } => { let Ok(d) = draft(&handle) else { return false }; *destination = d.clone(); list.push((url.to_string(), d)); }
                DownloadEvent::Finished { url, success, .. } => if let Some(i) = list.iter().position(|x| x.0 == url.as_str()) {
                    let (_, d) = list.remove(i);
                    if success { let app = handle.clone(); std::thread::spawn(move || arrived(&app, &d)); } else { let _ = fs::remove_file(d); }
                },
                _ => {}
            }
            true
        });
    #[cfg(target_os = "macos")]
    let builder = builder.data_store_identifier(SESSION);
    let window = match builder.build() { Ok(w) => w, Err(e) => { crate::in_dock(app, false); return Err(e.to_string()); } };
    let handle = app.clone();
    // À la fermeture, on retrouve SYNAPSE et l'écran Courses.
    window.on_window_event(move |event| if matches!(event, WindowEvent::Destroyed) { crate::in_dock(&handle, false); #[cfg(target_os = "macos")] let _ = handle.show(); crate::show(&handle); });
    let _ = window.set_focus();
    Ok(())
}
#[tauri::command(async)]
pub fn courses_site(app: AppHandle) -> Result<(), String> { open(&app)?; crate::hide(&app); Ok(()) }

/// Efface tout ce que le site a laissé sur ce Mac : connexion, cookies, cache.
#[tauri::command(async)]
pub fn courses_logout(app: AppHandle) -> Result<(), String> {
    if let Some(w) = app.get_webview_window(WINDOW) { return w.clear_all_browsing_data().map_err(|e| e.to_string()); }
    #[cfg(target_os = "macos")]
    {
        let all = tauri::async_runtime::block_on(app.fetch_data_store_identifiers()).map_err(|e| e.to_string())?;
        if all.contains(&SESSION) { tauri::async_runtime::block_on(app.remove_data_store(SESSION)).map_err(|_| "La session n'a pas pu être effacée. Quittez SYNAPSE, rouvrez-la et réessayez.".to_string())?; }
    }
    #[cfg(not(target_os = "macos"))] let _ = SESSION;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    /// Un ticket inventé, dans la mise en forme des vrais.
    fn sample(items: &str, total: &str) -> String {
        format!("   VILLE FICTIVE\n  Magasin 12345\n TVA: FR00000000000\n\n   *** VENTE *** \n\n{items}\nNombre de lignes d'article 6\n      -----------\nTOTAL [9] Articles      {total} €\n\nSOUS-TOTAL     17,59 €\nTOTAL TVA      0,97 €\n   Dont articles éligibles TR    18,56 €\nCB SANS CONTACT   18,56 €\n   TVA   HT   TTC\n11  5,50   0,97 €   17,59 €   18,56 €\nVOTRE SOLDE € CARTE U PRECEDENT : 0,47 €\n Date Heure Magasin Tpv Util Tick\n 05/01/27 10:56:39 12345   105   905   125105\n MERCI DE VOTRE VISITE\n")
    }
    const ITEMS: &str = "AIDE PATISSERIE\nLEVURE FICTIVE STSX8 88G       1,38 €   11\n      2 x     0,69 EUR\nFROMAGE LS\nPETIT FROMAGE L.PAST.27%MG 500G    5,05 €  11\n  1 x  5,05 EUR\nLAITS ET DERIVES\nLT UHT 1,2% FICTIF 1L   3,90 €  11\n  2 x  1,95 EUR\n";

    #[test]
    fn reads_a_ticket() {
        let t = ticket(&sample(ITEMS, "10,33")).unwrap();
        assert_eq!((t.id.as_str(), t.store.as_str(), t.date.as_str(), t.time.as_str(), t.total, t.gap), ("12345-2027-01-05-105-125105", "VILLE FICTIVE", "2027-01-05", "10:56", 1033, 0));
        assert_eq!(t.lines.len(), 3);
        assert_eq!(t.lines[0], Line { aisle: "AIDE PATISSERIE".into(), label: "LEVURE FICTIVE STSX8 88G".into(), qty: 2.0, kg: false, unit: 69, total: 138, off: 0 });
        assert_eq!((t.lines[2].label.as_str(), t.lines[2].unit, t.lines[2].aisle.as_str()), ("LT UHT 1,2% FICTIF 1L", 195, "LAITS ET DERIVES"));
        // Un ticket mal compris se voit : l'écart n'est pas nul.
        assert_eq!(ticket(&sample(ITEMS, "18,56")).unwrap().gap, 823);
    }
    #[test]
    fn reads_weights_discounts_and_returns() {
        let t = ticket(&sample("FRUITS ET LEGUMES\nPOMME FICTIVE VRAC  1,57 €  11\n  0,524 kg x  2,99 EUR/kg\nBANANE FICTIVE  2,00 €  11\n  1,005 x  1,99 EUR\nEPICERIE\nCAFE FICTIF 250G  4,00 €  11\n  1 x  4,00 EUR\nREMISE IMMEDIATE  -1,00 €\nRETOUR CONSIGNE  -0,20 €  11\n", "6,37")).unwrap();
        assert_eq!(t.gap, 0); assert_eq!(t.lines.len(), 4);
        assert!(t.lines[0].kg && t.lines[0].unit == 299 && (t.lines[0].qty - 0.524).abs() < 1e-9); assert!(t.lines[1].kg);
        assert_eq!((t.lines[2].unit, t.lines[2].off, t.lines[3].total), (400, -100, -20));
    }
    #[test]
    fn refuses_other_documents() { for no in ["", "Facture n° 12\nTotal 18,56 €", "*** VENTE ***\nA 1,00 € 11", &sample("", "0,00")] { assert!(ticket(no).is_none()); } }
    #[test]
    fn keeps_one_of_each() {
        let mut s = Store::default(); let t = ticket(&sample(ITEMS, "10,33")).unwrap();
        assert!(s.put(Ticket { file: "a.pdf".into(), ..t.clone() })); s.tickets[0].hidden = true;
        assert!(!s.put(Ticket { file: "a.pdf".into(), ..t.clone() })); assert!(s.tickets.len() == 1 && s.tickets[0].hidden);
        s.failed.push(("notice.pdf".into(), PARSER));
        assert_eq!(s.unread(vec!["a.pdf".into(), "b.pdf".into(), "notice.pdf".into()]), ["b.pdf"]);
        s.tickets[0].parser = 0; assert_eq!(s.unread(vec!["a.pdf".into()]), ["a.pdf"]);
    }
    #[test]
    fn keeps_corrected_lines() {
        let mut s = Store::default(); let t = ticket(&sample(ITEMS, "10,33")).unwrap(); s.put(Ticket { file: "a.pdf".into(), ..t.clone() });
        let mut lines = t.lines.clone(); lines[0].label = "LEVURE CORRIGEE".into(); lines[0].total = 100; lines[0].unit = 50;
        s.edit(&t.id, lines).unwrap(); assert!(s.tickets[0].edited && s.tickets[0].gap == 38); assert!(s.edit("autre", vec![]).is_err());
        // Une relecture automatique garde la correction et la marque comme à jour.
        s.tickets[0].parser = 0; s.put(Ticket { file: "a.pdf".into(), ..t.clone() });
        assert_eq!((s.tickets[0].lines[0].label.as_str(), s.tickets[0].parser, s.tickets.len()), ("LEVURE CORRIGEE", PARSER, 1));
        // Un fichier écrit avant cette version se relit.
        let old: Store = serde_json::from_str(r#"{"tickets":[],"fixes":{"PAIN":{"name":"Pain","n":0.4,"unit":"kg"}}}"#).unwrap(); assert_eq!(old.fixes["PAIN"].aisle, "");
    }
    #[test]
    fn refuses_odd_lines() {
        let ok = Line { aisle: "".into(), label: "PAIN".into(), qty: 1.0, kg: false, unit: 100, total: 100, off: 0 }; assert!(sound(&ok));
        for no in [Line { label: " ".into(), ..ok.clone() }, Line { qty: 0.0, ..ok.clone() }, Line { qty: f64::NAN, ..ok.clone() }, Line { off: 5, ..ok.clone() }, Line { total: i64::MAX / 2, ..ok.clone() }] { assert!(!sound(&no)); }
    }
    #[test]
    fn the_window_stays_on_the_web() {
        let ok = |u: &str| allowed(&Url::parse(u).unwrap(), false);
        assert!(ok("https://www.coursesu.com/espace-client") && ok("about:blank"));
        for no in ["http://www.coursesu.com/", "file:///etc/passwd", "http://127.0.0.1:8000/", "tauri://localhost/", "mailto:a@b.invalid"] { assert!(!ok(no), "{no}"); }
    }
}
