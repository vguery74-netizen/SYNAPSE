//! L'administratif : factures trouvées dans Mail et rangées dans le dossier choisi, contrats et déclarations.
//! Des règles fixes, sans IA. Aucun fichier du dossier n'est jamais modifié, renommé ni supprimé : SYNAPSE ne fait qu'en ajouter.
use crate::colis::{base64, capital, feed, mail_access, now, plain, quoted, read_mail, save};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::{fs, io::Write, path::{Path, PathBuf}, process::{Command, Stdio}, sync::{LazyLock, Mutex}};
use tauri::{AppHandle, Manager};

const DAY: i64 = 86_400;
const WINDOW: i64 = 90;
const SUBJECTS: &str = r"facture|invoice|\brecu\b|receipt|quittance|\bavoir\b|echeancier|avis d'echeance|justificatif de paiement|attestation fiscale";
static LOCK: Mutex<()> = Mutex::new(());
macro_rules! re { ($name:ident, $text:expr) => { static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($text).unwrap()); }; }

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
enum State { Found, Kept, Ignored }

/// Une facture vue dans un mail. Sans pièce jointe, elle est à récupérer sur le site du fournisseur.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct Invoice { id: String, merchant: String, subject: String, date: i64, amount: Option<String>, #[serde(rename = "hasFile")] has_file: bool, mail: String, files: Vec<String>, state: State }

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Regul { date: String, amount: f64 }
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Contract {
    id: String, name: String, provider: String, kind: String,
    /// Prochaine échéance connue ; préavis et durée d'une période, en mois.
    end: String, notice: u32, period: u32, renews: bool,
    amount: f64, freq: String, done_for: Option<String>,
    /// Prochaine régularisation (énergie, charges…), et les précédentes.
    regul: Option<String>, reguls: Vec<Regul>,
    docs: Vec<String>, note: String,
}
impl Default for Contract { fn default() -> Self { Self { id: String::new(), name: String::new(), provider: String::new(), kind: "Autre".into(), end: String::new(), notice: 0, period: 12, renews: true, amount: 0.0, freq: String::new(), done_for: None, regul: None, reguls: vec![], docs: vec![], note: String::new() } } }

/// Une déclaration qui revient. `every` : tous les combien de mois.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Duty { id: String, name: String, every: u32, next: String, link: String, note: String, done: Vec<String>, docs: Vec<String> }

#[derive(Debug, Default, Clone, Serialize, Deserialize)]
#[serde(default)]
struct Store { on: bool, folder: Option<String>, seen: Vec<(String, i64)>, invoices: Vec<Invoice>, contracts: Vec<Contract>, duties: Vec<Duty>, imported: Option<i64>, next: u64 }

#[derive(Debug, Clone, Deserialize)]
struct Mail { key: String, subject: String, from: String, date: i64, #[serde(default)] text: String, #[serde(default)] files: Vec<String> }
#[derive(Deserialize, Default)]
struct Inbox { messages: Vec<Mail>, seen: Vec<(String, i64)>, more: bool, #[serde(default)] failed: usize }

// --- Reconnaître une facture ---

fn is_pdf(name: &str) -> bool { name.to_lowercase().ends_with(".pdf") }

/// Le montant annoncé dans le mail, « 45,90 ».
fn amount(text: &str) -> Option<String> {
    re!(TOTAL, r"(?:montant|total|somme|prelevement|a payer|regle|amount|paye)[^0-9€]{0,40}((?:[0-9]{1,3}(?:[ .][0-9]{3})+|[0-9]{1,6})(?:[.,][0-9]{2})?) ?(?:€|eur)");
    let found: Vec<String> = TOTAL.captures_iter(text).map(|c| c[1].to_string()).collect();
    let raw = found.iter().find(|_| found.iter().all(|x| x == &found[0]))?;
    let (whole, cents) = match raw.rfind([',', '.']).filter(|i| raw.len() - i == 3) { Some(i) => (&raw[..i], &raw[i + 1..]), None => (&raw[..], "00") };
    Some(format!("{},{cents}", whole.replace([' ', '.'], "")))
}

fn invoice(mail: &Mail) -> Option<Invoice> {
    re!(FROM, r"^(.*?)<?([^<>\s@]+)@([^<>\s@]+)>?\s*$");
    re!(IS, r"\bfactures?\b|\binvoices?\b|\brecu (de|pour|d')|votre recu|\breceipt\b|\bquittance|\bavoir\b.{0,20}(n°|commande|facture)|\bechea?ncier\b|avis d'echeance|justificatif de paiement|attestation fiscale");
    re!(NOT, r"facturation electronique|sans facture|baisse[rz]? .{0,20}facture|reduire .{0,20}facture|economi|[0-9] ?%|webinaire|newsletter|devis|facture impayee|dernier rappel|remboursement .{0,30}(attente|disponible)");
    let subject = plain(&mail.subject);
    if !IS.is_match(&subject) || NOT.is_match(&subject) { return None; }
    let from = FROM.captures(mail.from.trim())?;
    re!(NOISE, r"(?i)\s*(\||-|–|:|via)\s.*$|^(no-?reply|ne pas repondre|service (client|facturation)|facturation|factures?|info|contact|billing)$");
    let shown = NOISE.replace(from[1].trim().trim_matches('"').trim(), "").trim().to_string();
    let domain = from[3].to_lowercase(); let labels: Vec<&str> = domain.split('.').collect();
    let merchant = if shown.chars().count() >= 2 { shown.chars().take(40).collect() } else { capital(labels[labels.len().saturating_sub(2)]) };
    Some(Invoice { id: String::new(), merchant, subject: mail.subject.chars().take(160).collect(), date: mail.date, amount: amount(&plain(&mail.text)), has_file: mail.files.iter().any(|f| is_pdf(f)), mail: mail.key.clone(), files: vec![], state: State::Found })
}

// --- Extraire les pièces jointes ---

/// « =?utf-8?B?…?= » et « UTF-8''… », les deux façons d'écrire un nom accentué.
fn name_of(head: &str) -> Option<String> {
    re!(STAR, r#"(?i)(?:file)?name\*(?:0\*)?=(?:utf-8|iso-8859-1)?'[^']*'([^;\s]+)"#); re!(PLAIN, r#"(?i)(?:file)?name="?([^";\n]+)"#); re!(WORD, r"=\?([^?]+)\?([bBqQ])\?([^?]*)\?=\s*");
    if let Some(c) = STAR.captures(head) { return Some(crate::colis::percent(&c[1])); }
    let raw = PLAIN.captures(head)?[1].trim().to_string();
    Some(WORD.replace_all(&raw, |c: &regex::Captures| String::from_utf8_lossy(&if c[2].eq_ignore_ascii_case("b") { base64(&c[3]) } else { quoted(&c[3].replace('_', " ")) }).into_owned()).into_owned())
}
/// Les PDF d'un mail brut. Un fichier qui n'en est pas vraiment un est écarté.
fn pdfs(source: &str, depth: usize) -> Vec<(String, Vec<u8>)> {
    let text = if depth == 0 { source.replace("\r\n", "\n") } else { source.to_string() };
    let Some((head, body)) = text.split_once("\n\n") else { return vec![] };
    let head = head.replace("\n ", " ").replace("\n\t", " "); let low = head.to_ascii_lowercase();
    if low.contains("content-type: multipart/") {
        re!(BOUNDARY, r#"(?i)boundary="?([^";\s]+)"#);
        let Some(mark) = BOUNDARY.captures(&head).map(|c| format!("--{}", &c[1])) else { return vec![] };
        return if depth > 6 { vec![] } else { body.split(&mark).skip(1).take(60).flat_map(|p| pdfs(p.trim_start_matches('\n'), depth + 1)).collect() };
    }
    let name = name_of(&head).unwrap_or_else(|| "facture.pdf".into());
    if !(low.contains("application/pdf") || is_pdf(&name)) { return vec![]; }
    let bytes = if low.contains("base64") { base64(body) } else if low.contains("quoted-printable") { quoted(body) } else { body.as_bytes().to_vec() };
    if bytes.starts_with(b"%PDF") { vec![(name, bytes)] } else { vec![] }
}
/// Laisse de côté les conditions générales quand il reste autre chose.
fn useful(all: Vec<(String, Vec<u8>)>) -> Vec<(String, Vec<u8>)> {
    re!(EXTRA, r"\bcgv?\b|\bcgu\b|condition|retractation|mentions|notice|brochure|tarif|garantie");
    let keep: Vec<bool> = all.iter().map(|f| !EXTRA.is_match(&plain(&f.0).replace(['_', '-'], " "))).collect();
    if keep.iter().any(|k| *k) { all.into_iter().zip(keep).filter(|x| x.1).map(|x| x.0).collect() } else { all }
}

// --- Le dossier ---

/// Un nom de fichier sûr : ni chemin, ni caractère réservé.
fn clean(text: &str, max: usize) -> String {
    let t: String = text.chars().map(|c| if c.is_control() || "/\\:*?\"<>|".contains(c) { ' ' } else { c }).collect();
    t.split_whitespace().collect::<Vec<_>>().join(" ").trim_matches(['.', ' ']).chars().take(max).collect::<String>().trim().to_string()
}
fn iso(at: i64) -> String {
    let z = at.div_euclid(DAY) + 719_468; let era = z.div_euclid(146_097); let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365; let doy = doe - (365 * yoe + yoe / 4 - yoe / 100); let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    format!("{:04}-{m:02}-{d:02}", yoe + era * 400 + i64::from(m <= 2))
}

/// Ajoute un fichier. Un contenu déjà présent n'est pas dupliqué ; un nom déjà pris reçoit un numéro. Rend le nom retenu.
pub(crate) fn store_file(folder: &Path, name: &str, bytes: &[u8]) -> Result<String, String> {
    let refused = |e: std::io::Error| if e.kind() == std::io::ErrorKind::PermissionDenied { "macOS refuse l'accès au dossier. Autorisez SYNAPSE dans Réglages Système, Confidentialité et sécurité, Fichiers et dossiers.".to_string() } else { format!("Le fichier n'a pas pu être rangé : {e}") };
    for entry in fs::read_dir(folder).map_err(refused)?.flatten() {
        if entry.metadata().is_ok_and(|m| m.is_file() && m.len() == bytes.len() as u64) && fs::read(entry.path()).is_ok_and(|b| b == bytes) { return Ok(entry.file_name().to_string_lossy().into_owned()); }
    }
    let (stem, ext) = name.rsplit_once('.').unwrap_or((name, "pdf"));
    for n in 1..200 {
        let name = if n == 1 { format!("{stem}.{ext}") } else { format!("{stem} {n}.{ext}") };
        match fs::OpenOptions::new().write(true).create_new(true).open(folder.join(&name)) {
            Ok(mut f) => { if let Err(e) = f.write_all(bytes).and_then(|_| f.sync_all()) { let _ = fs::remove_file(folder.join(&name)); return Err(refused(e)); } return Ok(name); }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(refused(e)),
        }
    }
    Err("Trop de fichiers portent déjà ce nom.".into())
}

#[derive(Debug, Serialize)]
struct Doc { name: String, date: String, size: u64 }
/// Les documents du dossier. Un fichier resté dans iCloud est listé sans être téléchargé.
fn docs(folder: &Path) -> Result<Vec<Doc>, String> {
    re!(DATED, r"^([0-9]{4}-[0-9]{2}-[0-9]{2})\b"); re!(WAITING, r"^\.(.+)\.icloud$");
    let list = fs::read_dir(folder).map_err(|_| "Le dossier des factures n'est pas accessible. Choisissez-le de nouveau, ou autorisez SYNAPSE dans Réglages Système, Fichiers et dossiers.".to_string())?;
    let mut all: Vec<Doc> = list.flatten().filter_map(|e| {
        let raw = e.file_name().to_string_lossy().into_owned(); let name = WAITING.captures(&raw).map_or(raw.clone(), |c| c[1].to_string());
        let m = e.metadata().ok()?;
        if !m.is_file() || name.starts_with('.') || !["pdf", "png", "jpg", "jpeg", "heic", "doc", "docx", "odt", "txt"].contains(&name.rsplit('.').next()?.to_lowercase().as_str()) { return None; }
        let date = DATED.captures(&name).map(|c| c[1].to_string()).unwrap_or_else(|| iso(m.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_secs() as i64)));
        Some(Doc { name, date, size: m.len() })
    }).collect();
    all.sort_by(|a, b| b.date.cmp(&a.date).then(a.name.cmp(&b.name))); all.truncate(5000);
    Ok(all)
}

// --- Le fichier de SYNAPSE ---

fn path(app: &AppHandle) -> Result<PathBuf, String> { Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse").join("administratif.json")) }

/// Vos contrats ne sont nulle part ailleurs : un fichier illisible est mis de côté, et la dernière sauvegarde reprend sa place.
fn load(file: &Path) -> Store {
    let Ok(text) = fs::read_to_string(file) else { return Store::default() };
    if let Ok(s) = serde_json::from_str(&text) { return s; }
    let _ = fs::rename(file, file.with_file_name(format!("administratif-illisible-{}.json", now())));
    copies(file).iter().rev().find_map(|c| serde_json::from_str(&fs::read_to_string(c).ok()?).ok()).unwrap_or_default()
}
fn copies(file: &Path) -> Vec<PathBuf> {
    let mut all: Vec<PathBuf> = fs::read_dir(file.with_file_name("Sauvegardes")).map(|d| d.flatten().map(|e| e.path()).filter(|p| p.file_name().is_some_and(|n| n.to_string_lossy().starts_with("administratif-"))).collect()).unwrap_or_default();
    all.sort(); all
}
fn change<T>(file: &PathBuf, work: impl FnOnce(&mut Store) -> T) -> Result<T, String> {
    let _one = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut store = load(file); let out = work(&mut store); save(file, &store)?;
    // Une copie par jour, dix jours gardés.
    let copy = file.with_file_name("Sauvegardes").join(format!("administratif-{}.json", iso(now())));
    if !copy.exists() { save(&copy, &store)?; let all = copies(file); for old in all.iter().take(all.len().saturating_sub(10)) { let _ = fs::remove_file(old); } }
    Ok(out)
}

impl Store {
    fn learn(&mut self, mails: Vec<Mail>) {
        for m in mails {
            if self.seen.iter().any(|s| s.0 == m.key) { continue; }
            if let Some(mut i) = invoice(&m) { self.next += 1; i.id = self.next.to_string(); self.invoices.push(i); }
            self.seen.push((m.key, m.date));
        }
        self.invoices.sort_by_key(|i| -i.date);
    }
    fn tidy(&mut self, now: i64) {
        self.seen.retain(|s| s.1 > now - (WINDOW + 5) * DAY);
        // Une facture en attente reste ; une facture traitée est oubliée après un an, son fichier reste dans le dossier.
        self.invoices.retain(|i| i.state == State::Found || i.date > now - 365 * DAY);
    }
    fn view(&self, state: &str, notice: Option<String>, more: bool) -> serde_json::Value {
        let (list, problem) = match &self.folder { Some(f) => match docs(Path::new(f)) { Ok(d) => (d, None), Err(e) => (vec![], Some(e)) }, None => (vec![], None) };
        serde_json::json!({ "state": state, "on": self.on, "folder": self.folder.as_ref().and_then(|f| Path::new(f).file_name()).map(|n| n.to_string_lossy()), "docs": list, "notice": notice.or(problem), "more": more,
            "invoices": self.invoices.iter().filter(|i| i.state == State::Found).collect::<Vec<_>>(), "contracts": self.contracts, "duties": self.duties, "imported": self.imported.is_some() })
    }
}

fn shown(app: &AppHandle, state: &str, notice: Option<String>, more: bool) -> Result<serde_json::Value, String> {
    let store = load(&path(app)?);
    Ok(crate::module::patient(app, store.folder.is_some(), || store.view(state, notice, more)))
}

/// Ce que SYNAPSE sait déjà, sans ouvrir Mail.
#[tauri::command(async)]
pub fn admin_state(app: AppHandle) -> Result<serde_json::Value, String> { let on = load(&path(&app)?).on; shown(&app, if on { "ok" } else { "ask" }, None, false) }

/// Le même état, après avoir cherché les nouvelles factures dans Mail.
#[tauri::command(async)]
pub fn admin_glance(app: AppHandle, ask: bool, open: bool) -> Result<serde_json::Value, String> {
    let file = path(&app)?;
    if ask { change(&file, |s| s.on = true)?; }
    let store = load(&file);
    if !store.on { return shown(&app, "ask", None, false); }
    let (mut state, mut more, mut notice) = (mail_access(&app, ask, open)?, false, None);
    if state == "ok" {
        match read_mail::<Inbox>(&store.seen, WINDOW, SUBJECTS, "a^", true) {
            Some(read) => {
                more = read.more;
                if read.failed > 0 { notice = Some("Certains mails n'ont pas pu être lus.".into()); if read.messages.is_empty() { state = "error".into(); } }
                change(&file, |s| { s.learn(read.messages); for x in read.seen { if !s.seen.iter().any(|y| y.0 == x.0) { s.seen.push(x); } } s.tidy(now()); })?;
            }
            None => state = "error".into(),
        }
    }
    shown(&app, &state, notice, more)
}

/// Une date « aaaa-mm-jj » plausible.
fn dated(text: &str) -> bool { re!(ISO, r"^[12][0-9]{3}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$"); ISO.is_match(text) }
fn valid(contracts: &[Contract], duties: &[Duty]) -> Result<(), String> {
    for c in contracts { if c.id.is_empty() || c.name.trim().is_empty() || !dated(&c.end) || c.regul.as_ref().is_some_and(|d| !dated(d)) || !c.amount.is_finite() || c.period == 0 { return Err(format!("Contrat « {} » : il manque un nom ou une date.", c.name)); } }
    for d in duties { if d.id.is_empty() || d.name.trim().is_empty() || !dated(&d.next) || !(1..=120).contains(&d.every) { return Err(format!("Déclaration « {} » : il manque un nom ou une date.", d.name)); } if !d.link.is_empty() && !d.link.starts_with("https://") { return Err("Le lien d'une déclaration doit commencer par https://.".into()); } }
    if contracts.len() + duties.len() > 2000 { return Err("Trop d'éléments.".into()); }
    Ok(())
}
/// Enregistre les contrats et les déclarations tels qu'ils sont à l'écran.
#[tauri::command(async)]
pub fn admin_save(app: AppHandle, contracts: Vec<Contract>, duties: Vec<Duty>, imported: bool) -> Result<(), String> {
    valid(&contracts, &duties)?;
    change(&path(&app)?, |s| { s.contracts = contracts; s.duties = duties; if imported { s.imported.get_or_insert(now()); } })
}

/// Le dossier des factures, s'il est choisi.
pub(crate) fn folder(app: &AppHandle) -> Option<PathBuf> { load(&path(app).ok()?).folder.map(PathBuf::from) }
/// « 2026-12-30 » devient « 30/12/2026 ».
pub(crate) fn iso_day(iso: &str) -> String { iso.split('-').rev().collect::<Vec<_>>().join("/") }

/// Ouvre le choix d'un dossier ou d'un fichier, devant SYNAPSE. Rien si l'utilisateur annule.
fn choose(app: &AppHandle, script: &str) -> Option<PathBuf> { read_choice(app, script).map(PathBuf::from) }
pub(crate) fn read_choice(app: &AppHandle, script: &str) -> Option<String> {
    crate::set_above(app, false);
    let out = Command::new("/usr/bin/osascript").args(["-e", "activate", "-e", script]).stdin(Stdio::null()).stderr(Stdio::null()).output();
    crate::set_above(app, true); crate::show(app);
    let text = out.ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())?;
    (!text.is_empty()).then_some(text)
}

#[tauri::command(async)]
pub fn admin_folder(app: AppHandle) -> Result<bool, String> {
    let Some(folder) = choose(&app, "POSIX path of (choose folder with prompt \"Le dossier où vos factures sont rangées\")") else { return Ok(false) };
    if !folder.is_dir() { return Err("Ce dossier n'est pas accessible.".into()); }
    change(&path(&app)?, |s| s.folder = Some(folder.to_string_lossy().into_owned())).map(|_| true)
}

/// Range la facture d'un mail dans le dossier : « 2026-12-29 Fournisseur 45,90 EUR.pdf ».
#[tauri::command(async)]
pub fn admin_keep(app: AppHandle, id: String) -> Result<Vec<String>, String> {
    let file = path(&app)?; let store = load(&file);
    let folder = PathBuf::from(store.folder.as_ref().ok_or("Choisissez d'abord le dossier de vos factures.")?);
    let i = store.invoices.iter().find(|i| i.id == id && i.state == State::Found).ok_or("Cette facture n'est plus dans la liste.")?;
    let key = serde_json::to_string(&i.mail).map_err(|e| e.to_string())?;
    let script = format!("(() => {{ const m = Application(\"Mail\").inbox.messages.whose({{ messageId: {key} }})[0]; if (m.messageSize() > 40000000) throw new Error(\"trop gros\"); return m.source(); }})()");
    let source = feed("/usr/bin/osascript", &["-l", "JavaScript", "-"], &script, 90).ok_or("Mail n'a pas rendu ce message. Ouvrez Mail, puis réessayez.")?;
    let found = useful(pdfs(&String::from_utf8_lossy(&source), 0));
    if found.is_empty() { return Err("Aucun PDF lisible dans ce mail. Ouvrez-le pour récupérer la facture.".into()); }
    let base = format!("{} {}{}", iso(i.date), clean(&i.merchant, 40), i.amount.as_ref().filter(|_| found.len() == 1).map_or(String::new(), |a| format!(" {a} EUR")));
    let names = crate::module::patient(&app, true, || found.iter().map(|(_, b)| store_file(&folder, &format!("{base}.pdf"), b)).collect::<Result<Vec<_>, _>>())?;
    change(&file, |s| if let Some(i) = s.invoices.iter_mut().find(|i| i.id == id) { i.state = State::Kept; i.files = names.clone(); })?;
    Ok(names)
}

/// Sort une facture de la liste, ou l'y remet. Le mail n'est pas touché.
#[tauri::command(async)]
pub fn admin_ignore(app: AppHandle, id: String, ignored: bool) -> Result<(), String> { change(&path(&app)?, |s| if let Some(i) = s.invoices.iter_mut().find(|i| i.id == id) { i.state = if ignored { State::Ignored } else { State::Found }; }) }

/// Copie dans le dossier un document choisi sur le Mac. L'original reste où il est.
#[tauri::command(async)]
pub fn admin_attach(app: AppHandle) -> Result<Option<String>, String> {
    let folder = PathBuf::from(load(&path(&app)?).folder.ok_or("Choisissez d'abord le dossier de vos factures.")?);
    let Some(from) = choose(&app, "POSIX path of (choose file with prompt \"Le document à joindre\" of type {\"pdf\", \"public.image\", \"doc\", \"docx\", \"odt\", \"txt\"})") else { return Ok(None) };
    if fs::metadata(&from).map_err(|_| "Ce fichier n'est pas lisible.")?.len() > 100_000_000 { return Err("Ce fichier dépasse 100 Mo.".into()); }
    let bytes = fs::read(&from).map_err(|_| "Ce fichier n'est pas lisible.")?;
    store_file(&folder, &clean(&from.file_name().unwrap_or_default().to_string_lossy(), 120), &bytes).map(Some)
}

/// Ouvre un document du dossier, ou le dossier lui-même.
#[tauri::command(async)]
pub fn admin_open(app: AppHandle, name: String) -> Result<(), String> {
    let folder = PathBuf::from(load(&path(&app)?).folder.ok_or("Aucun dossier choisi.")?);
    if name.contains('/') || name.starts_with('.') { return Err("Nom de fichier non valable.".into()); }
    let target = if name.is_empty() { folder } else { folder.join(&name) };
    if Command::new("/usr/bin/open").arg(target).stderr(Stdio::null()).status().is_ok_and(|s| s.success()) { Ok(()) } else { Err("Ce document n'est plus dans le dossier.".into()) }
}
#[tauri::command(async)]
pub fn admin_mail(app: AppHandle, id: String) -> Result<(), String> { crate::widgets::open_mail(load(&path(&app)?).invoices.into_iter().find(|i| i.id == id).ok_or("Mail introuvable.")?.mail) }

/// Les contrats de PRISM, lus sans rien y changer.
#[tauri::command(async)]
pub fn admin_prism(app: AppHandle) -> Result<serde_json::Value, String> { crate::budget::answer(&crate::module::ask(&app, "synapse-budget", &["--contrats"], true)?, "contracts") }

#[cfg(test)]
mod tests {
    use super::*;
    const T: i64 = 1_798_502_400; // 29 décembre 2026
    fn mail(from: &str, subject: &str, text: &str, files: &[&str]) -> Mail { Mail { key: subject.into(), subject: subject.into(), from: from.into(), date: T, text: text.into(), files: files.iter().map(|f| f.to_string()).collect() } }

    #[test]
    fn finds_invoices() {
        let one = |s: &str| invoice(&mail("Énergie Fictive <facture@energie-fictive.example>", s, "Montant TTC : 1 245,90 €. Merci.", &["Facture_12.PDF"]));
        for s in ["Votre facture du 28 décembre", "Facture n° 2026-12", "Your invoice #123", "Votre reçu", "Reçu pour votre achat", "Quittance de loyer décembre", "Votre avis d’échéance", "Votre échéancier 2027"] { assert!(one(s).is_some(), "{s}"); }
        for s in ["Baissez votre facture d'énergie", "-20 % sur votre facture", "Devis et facture : notre webinaire", "Réunion du 5", "Nous avons bien reçu votre message", "Remboursement de facture en attente"] { assert!(one(s).is_none(), "{s}"); }
        let i = one("Votre facture").unwrap(); assert_eq!((i.merchant.as_str(), i.amount.as_deref(), i.has_file), ("Énergie Fictive", Some("1245,90"), true));
        assert!(!invoice(&mail("noreply@telecom-fictif.example", "Votre facture est disponible", "", &["logo.png"])).unwrap().has_file);
        assert_eq!(invoice(&mail("noreply@telecom-fictif.example", "Votre facture", "", &[])).unwrap().merchant, "Telecom-fictif");
        for (t, want) in [("total : 12,00 € dont montant tva 2,00 €", None), ("a payer 45 €", Some("45,00")), ("montant : 45,90 eur. montant : 45,90 €", Some("45,90")), ("rien", None)] { assert_eq!(amount(t).as_deref(), want, "{t}"); }
    }

    #[test]
    fn extracts_pdfs() {
        let source = "Subject: x\r\nContent-Type: multipart/mixed; boundary=\"B1\"\r\n\r\n--B1\r\nContent-Type: multipart/alternative; boundary=B2\r\n\r\n--B2\r\nContent-Type: text/plain\r\n\r\nBonjour\r\n--B2--\r\n--B1\r\nContent-Type: application/pdf;\r\n name=\"=?utf-8?B?RmFjdHVyZSBkw6ljLnBkZg==?=\"\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment\r\n\r\nJVBERi0xLjQK\r\nZmlj\r\n--B1\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''CGV%202026.pdf\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0xLjQK\r\n--B1\r\nContent-Type: application/pdf; name=\"faux.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nTVqQAAMAAAA=\r\n--B1--\r\n";
        let all = pdfs(source, 0);
        assert_eq!(all.iter().map(|f| f.0.as_str()).collect::<Vec<_>>(), ["Facture déc.pdf", "CGV 2026.pdf"]); assert_eq!(all[0].1, b"%PDF-1.4\nfic");
        assert_eq!(useful(all.clone()).len(), 1); assert_eq!(useful(all[1..].to_vec()).len(), 1, "des conditions seules restent proposées");
        for bad in ["", "a", "Content-Type: multipart/mixed\n\n--"] { assert!(pdfs(bad, 0).is_empty()); }
    }

    fn room(name: &str) -> PathBuf { let d = std::env::temp_dir().join(format!("synapse-admin-{name}-{}", std::process::id())); let _ = fs::remove_dir_all(&d); fs::create_dir_all(&d).unwrap(); d }

    #[test]
    fn files_are_added_never_replaced() {
        let d = room("dossier"); fs::write(d.join("Ancienne facture.pdf"), "vieux").unwrap(); fs::write(d.join(".cache.pdf"), "x").unwrap(); fs::write(d.join(".Dans iCloud.pdf.icloud"), "x").unwrap(); fs::write(d.join("app.dmg"), "x").unwrap();
        let name = format!("{} {}.pdf", iso(T), clean("../Énergie/Fictive: ", 40)); assert_eq!(name, "2026-12-29 Énergie Fictive.pdf");
        assert_eq!(store_file(&d, &name, b"un").unwrap(), name); assert_eq!(store_file(&d, &name, b"un").unwrap(), name, "le même contenu n'est pas doublé");
        assert_eq!(store_file(&d, &name, b"deux").unwrap(), "2026-12-29 Énergie Fictive 2.pdf"); assert_eq!(store_file(&d, "autre.pdf", b"vieux").unwrap(), "Ancienne facture.pdf");
        assert_eq!(fs::read(d.join("Ancienne facture.pdf")).unwrap(), b"vieux"); assert_eq!(fs::read(d.join(&name)).unwrap(), b"un");
        let list = docs(&d).unwrap(); assert_eq!(list.len(), 4); assert!(list.iter().any(|f| f.name == "Dans iCloud.pdf")); assert_eq!(list.iter().find(|f| f.name == name).unwrap().date, "2026-12-29");
        assert!(docs(&d.join("absent")).is_err()); fs::remove_dir_all(d).unwrap();
        for (at, want) in [(0, "1970-01-01"), (951_782_400, "2000-02-29"), (T, "2026-12-29")] { assert_eq!(iso(at), want); }
    }

    #[test]
    fn contracts_survive_a_damaged_file() {
        let d = room("fichier"); let file = d.join("administratif.json");
        let c = Contract { id: "1".into(), name: "Énergie".into(), end: "2027-03-01".into(), ..Default::default() };
        change(&file, |s| { s.contracts = vec![c.clone()]; s.learn(vec![mail("a@b.example", "Votre facture", "", &[]), mail("a@b.example", "Votre facture", "", &[]), mail("a@b.example", "Bonjour", "", &[])]); }).unwrap();
        let s = load(&file); assert_eq!((s.contracts.len(), s.invoices.len(), s.seen.len()), (1, 1, 2));
        fs::write(&file, "{abîmé").unwrap(); assert_eq!(load(&file).contracts, [c], "la sauvegarde du jour reprend la place");
        assert!(fs::read_dir(&d).unwrap().flatten().any(|e| e.file_name().to_string_lossy().contains("illisible"))); fs::remove_dir_all(d).unwrap();
        let mut s = s; s.invoices[0].state = State::Kept; s.tidy(T + 400 * DAY); assert!(s.invoices.is_empty() && s.seen.is_empty() && s.contracts.len() == 1);
    }

    #[test]
    fn refuses_bad_entries() {
        let c = Contract { id: "1".into(), name: "A".into(), end: "2027-03-01".into(), ..Default::default() }; let d = Duty { id: "1".into(), name: "D".into(), every: 1, next: "2027-01-05".into(), ..Default::default() };
        assert!(valid(&[c.clone()], &[d.clone()]).is_ok());
        for bad in [Contract { end: "demain".into(), ..c.clone() }, Contract { name: " ".into(), ..c.clone() }, Contract { regul: Some("2027-13-01".into()), ..c.clone() }, Contract { period: 0, ..c }] { assert!(valid(&[bad], &[]).is_err()); }
        for bad in [Duty { every: 0, ..d.clone() }, Duty { link: "javascript:x".into(), ..d.clone() }, Duty { next: String::new(), ..d }] { assert!(valid(&[], &[bad]).is_err()); }
        // Ce que l'écran envoie, avec les noms qu'il emploie.
        let from: Contract = serde_json::from_str(r#"{"id":"1","name":"A","end":"2027-01-01","doneFor":"2027-01-01","reguls":[{"date":"2026-03-01","amount":-12.5}]}"#).unwrap(); assert_eq!((from.done_for.as_deref(), from.reguls.len(), from.period), (Some("2027-01-01"), 1, 12));
    }
}
