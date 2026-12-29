//! Le widget Colis : il trouve les commandes dans Mail par des règles fixes, sans IA, et demande leur statut à La Poste.
//! Aucun lien reçu par mail n'est ouvert : les adresses de suivi sont construites ici, sur les sites officiels.
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::{fs, io::{Read, Write}, path::PathBuf, process::{Command, Stdio}, sync::{LazyLock, Mutex}, time::{Duration, SystemTime, UNIX_EPOCH}};
use tauri::{AppHandle, Manager};

const DAY: i64 = 86_400;
/// Les mails relus, et la durée de vie d'un colis sans nouvelle : à l'écran, puis dans le fichier.
const WINDOW: i64 = 30;
const SHOWN: i64 = 45;
const KEPT: i64 = 60;
/// Les objets à regarder, sans accents.
const SUBJECTS: &str = r"commande|colis|livr|exped|suivi|achemin|point relais|retrait|preparation|achat|order|parcel|package|shipped|deliver|dispatch|on its way";
const SENDERS: &str = r"laposte|colissimo|chronopost|mondial ?relay|\bdpd\b|colis ?prive|pickup";
static LOCK: Mutex<()> = Mutex::new(());

macro_rules! re { ($name:ident, $text:expr) => { static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($text).unwrap()); }; }

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Step { Ordered, Prepared, Shipped, Out, Pickup, Problem, Returned, Cancelled, Delivered }
impl Step {
    fn is_final(self) -> bool { matches!(self, Step::Returned | Step::Cancelled | Step::Delivered) }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Carrier { Colissimo, Chronopost, Mondial, Dpd, Prive }
impl Carrier {
    const ALL: [Carrier; 5] = [Carrier::Colissimo, Carrier::Chronopost, Carrier::Mondial, Carrier::Dpd, Carrier::Prive];
    fn name(self) -> &'static str { match self { Self::Colissimo => "Colissimo", Self::Chronopost => "Chronopost", Self::Mondial => "Mondial Relay", Self::Dpd => "DPD", Self::Prive => "Colis Privé" } }
    fn named_in(self, text: &str) -> bool {
        re!(C, r"\bcolissimo\b"); re!(H, r"\bchronopost\b"); re!(M, r"\bmondial ?relay\b"); re!(D, r"\bdpd\b"); re!(P, r"\bcolis ?prive\b");
        match self { Self::Colissimo => &C, Self::Chronopost => &H, Self::Mondial => &M, Self::Dpd => &D, Self::Prive => &P }.is_match(text)
    }
    /// Le transporteur dont c'est la vraie adresse d'envoi.
    fn of_domain(domain: &str) -> Option<Self> {
        let is = |d: &str| domain == d || domain.ends_with(&format!(".{d}"));
        if is("chronopost.fr") || is("chronopost.com") { Some(Self::Chronopost) }
        else if is("laposte.fr") || is("notif-colissimo-laposte.info") || is("colissimo.fr") { Some(Self::Colissimo) }
        else if is("mondialrelay.fr") || is("mondialrelay.com") { Some(Self::Mondial) }
        else if is("dpd.fr") || is("dpd.com") { Some(Self::Dpd) }
        else if is("colisprive.com") || is("colisprive.fr") { Some(Self::Prive) } else { None }
    }
    /// La Poste suit aussi les Chronopost.
    fn is_live(self) -> bool { matches!(self, Self::Colissimo | Self::Chronopost) }
}

#[derive(Debug, Clone, Deserialize)]
struct Mail { key: String, subject: String, from: String, date: i64, #[serde(default)] text: String, #[serde(default)] source: String }

#[derive(Debug, Clone, PartialEq)]
struct Found { step: Step, carrier: Option<Carrier>, number: Option<String>, order: Option<String>, merchant: Option<String>, domain: String, official: bool, zip: Option<String> }

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct Live { step: Step, label: String, date: i64 }

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Parcel {
    id: String, merchant: Option<String>, domain: Option<String>, carrier: Option<Carrier>, number: Option<String>, order: Option<String>, zip: Option<String>,
    mail: String, events: Vec<(i64, Step)>, live: Option<Live>, #[serde(default)] done: bool,
}
impl Parcel {
    /// L'étape où en est le colis. Les mails arrivent parfois dans le désordre : une étape ne recule pas, sauf après un incident.
    fn now(&self) -> (Step, i64) {
        let mut events = self.events.clone();
        events.sort_by_key(|e| e.0);
        let mut at = events.first().map_or((Step::Ordered, 0), |e| (e.1, e.0));
        for (date, step) in events {
            if at.0.is_final() { break; }
            if step as u8 >= at.0 as u8 || at.0 == Step::Problem { at = (step, date); }
        }
        match &self.live { Some(l) if !at.0.is_final() => (l.step, l.date), _ => at }
    }
    fn last(&self) -> i64 { self.events.iter().map(|e| e.0).chain(self.live.iter().map(|l| l.date)).max().unwrap_or(0) }
    fn is_open(&self) -> bool { !self.done && !self.now().0.is_final() }
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
struct Store { on: bool, seen: Vec<(String, i64)>, parcels: Vec<Parcel>, doubtful: Vec<i64>, next: u64 }

// --- Lire un mail ---

/// Minuscules, sans accents ni espaces répétés.
pub(crate) fn plain(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars().flat_map(char::to_lowercase) {
        match c {
            'à' | 'â' | 'ä' | 'á' => out.push('a'), 'é' | 'è' | 'ê' | 'ë' => out.push('e'), 'î' | 'ï' | 'í' => out.push('i'), 'ô' | 'ö' | 'ó' => out.push('o'), 'ù' | 'û' | 'ü' | 'ú' => out.push('u'), 'ç' => out.push('c'),
            '’' | '‘' | '`' => out.push('\''), 'œ' => out.push_str("oe"), 'º' => out.push('°'),
            '\u{300}'..='\u{36f}' | '\u{200b}'..='\u{200f}' | '\u{ad}' | '\u{feff}' => {}
            c if c.is_whitespace() || c.is_control() => { if !out.ends_with(' ') { out.push(' '); } }
            c => out.push(c),
        }
    }
    out.trim().to_string()
}

pub(crate) fn percent(text: &str) -> String {
    let b = text.as_bytes(); let (mut out, mut i) = (Vec::with_capacity(b.len()), 0);
    while i < b.len() {
        let hex = |x: Option<&u8>| x.and_then(|c| (*c as char).to_digit(16));
        if let (b'%', Some(h), Some(l)) = (b[i], hex(b.get(i + 1)), hex(b.get(i + 2))) { out.push((h * 16 + l) as u8); i += 3; } else { out.push(b[i]); i += 1; }
    }
    String::from_utf8_lossy(&out).into_owned()
}

pub(crate) fn base64(text: &str) -> Vec<u8> {
    let (mut out, mut acc, mut bits) = (Vec::new(), 0u32, 0);
    for c in text.bytes() {
        let v = match c { b'A'..=b'Z' => c - b'A', b'a'..=b'z' => c - b'a' + 26, b'0'..=b'9' => c - b'0' + 52, b'+' => 62, b'/' => 63, _ => continue };
        acc = (acc << 6) | v as u32; bits += 6;
        if bits >= 8 { bits -= 8; out.push((acc >> bits) as u8); acc &= (1 << bits) - 1; }
    }
    out
}
pub(crate) fn quoted(text: &str) -> Vec<u8> {
    let b = text.as_bytes(); let (mut out, mut i) = (Vec::with_capacity(b.len()), 0);
    while i < b.len() {
        if b[i] != b'=' { out.push(b[i]); i += 1; continue; }
        if b.get(i + 1) == Some(&b'\n') { i += 2; continue; }
        if b.get(i + 1) == Some(&b'\r') { i += if b.get(i + 2) == Some(&b'\n') { 3 } else { 2 }; continue; }
        let hex = |x: Option<&u8>| x.and_then(|c| (*c as char).to_digit(16));
        if let (Some(h), Some(l)) = (hex(b.get(i + 1)), hex(b.get(i + 2))) { out.push((h * 16 + l) as u8); i += 3; } else { out.push(b'='); i += 1; }
    }
    out
}
/// Les parties en texte d'un mail brut, décodées. Les pièces jointes sont ignorées.
pub(crate) fn parts(source: &str, depth: usize) -> String {
    let text = source.replace("\r\n", "\n");
    let Some((head, body)) = text.split_once("\n\n") else { return String::new() };
    let head = head.replace("\n ", " ").replace("\n\t", " "); let low = head.to_ascii_lowercase();
    let field = |name: &str| low.lines().position(|l| l.starts_with(name)).and_then(|n| head.lines().nth(n)).unwrap_or("").to_string();
    let kind = field("content-type:"); let kind_low = kind.to_ascii_lowercase();
    if kind_low.contains("multipart/") {
        re!(BOUNDARY, r#"(?i)boundary="?([^";\s]+)"#);
        let Some(mark) = BOUNDARY.captures(&kind).map(|c| format!("--{}", &c[1])) else { return String::new() };
        if depth > 6 { return String::new(); }
        return body.split(&mark).skip(1).take(40).map(|p| parts(p.trim_start_matches('\n'), depth + 1)).collect::<Vec<_>>().join("\n");
    }
    if !(kind_low.contains("text/") || kind.is_empty()) || low.contains("content-disposition: attachment") { return String::new(); }
    let coding = field("content-transfer-encoding:").to_ascii_lowercase();
    let bytes = if coding.contains("base64") { base64(body) } else if coding.contains("quoted") { quoted(body) } else { return body.into() };
    String::from_utf8_lossy(&bytes).into_owned()
}
/// Les adresses web d'un mail, y compris celles cachées dans un lien de redirection.
fn links(mail: &Mail) -> String {
    re!(URL, r#"(?i)https?://[^\s"'<>]+"#);
    let all = parts(&mail.source, 0) + "\n" + &mail.text;
    URL.find_iter(&all).take(400).map(|m| percent(&percent(&m.as_str().replace("&amp;", "&")))).collect::<Vec<_>>().join(" \n").to_lowercase()
}

/// Les étapes, de la plus sûre à la plus vague. `subject` : l'objet est plus fiable que le corps.
fn step_of(text: &str, subject: bool) -> Option<Step> {
    re!(CANCELLED, r"(commande|colis|livraison).{0,40}\bannule|annulation de (votre|la) commande|order.{0,30}cancell?ed");
    re!(PROBLEM, r"n'a (pas|pas pu|malheureusement pas pu) (pu )?(etre|ete) (livre|distribue|remis)|(echec|incident|probleme|retard).{0,20}(livraison|colis|commande)|(livraison|colis|commande).{0,30}(retarde|en retard|echou|impossible|bloque)|vous etiez absent|en votre absence|delivery (failed|attempt|delay)|missed delivery");
    re!(BACK, r"retourne a l'expediteur|retour a l'expediteur|returned to sender");
    re!(TAKEN, r"(a (bien )?ete|avez (bien )?) ?(bien )?(retire|recupere)|remis (en main propre|au destinataire|contre signature)");
    re!(PICKUP, r"(disponible|arrive|livre|depose|attend|pret).{0,45}(relais|locker|consigne|point de retrait|bureau de poste|pickup|en magasin)|a retirer|pret a etre (retire|recupere)|(venez|vous pouvez) (le |la )?(retirer|recuperer)|(ready|available) for (pickup|collection)|code de retrait");
    re!(DELIVERED, r"^(\[[^\]]*\] ?)?livree? ?:|(a|ont) (bien )?ete (bien )?(livre|distribue)|(est|sont) (bien )?livree?s?( !|\.|$)|\bcolis livre\b|commande livree|livraison (effectuee|reussie|terminee)|(has|have) been delivered|was delivered|^delivered");
    re!(OUT, r"en cours de livraison|en livraison|(sera|seront|etre) livree?s? (ce jour|aujourd'hui|ce matin|cet apres-midi)|(livraison|livre|arrive|arrivee).{0,20}aujourd'hui|out for delivery|arriving today|votre livreur|livreur est en route");
    re!(SHIPPED, r"\bexpedie|expedition (de votre|confirmee)|(est|sont) (en route|en chemin|partie?s?)|en transit|achemine|a quitte|pris en charge|(remis|confie)e?s? (a |au )(notre |votre )?(transporteur|la poste|colissimo|chronopost|mondial|dpd|colis prive)|(sera|seront|etre|bientot) livree?s?|arrive (demain|bientot|le )|livraison prevue|shipped|on (its|the) way|dispatched|in transit|entre nos mains");
    re!(PREPARED, r"en (cours de )?preparation|preparons|pret a etre expedie|sera (bientot )?expedie|being prepared|processing your order");
    re!(ORDERED, r"(confirmation|confirmee?|merci|recue?|enregistree?|validee?|recapitulatif|accuse).{0,40}(commande|achat)|(commande|achat).{0,60}(confirme|recue|enregistre|valide|acceptee)|order.{0,30}(confirm|received|placed)|(thank you|thanks) for your (order|purchase)");
    // « Une fois votre colis livré », « ne sera pas expédié » : ce n'est pas arrivé.
    re!(NOT_YET, r"(une fois|lorsqu|quand|des qu|apres|jusqu|avant|\bsi\b|sera|seront|\bva\b|vont|when|once)[^.!?]{0,60}$");
    let happened = |re: &Regex| re.find_iter(text).any(|m| !NOT_YET.is_match(&text[..m.start()]));
    if subject && CANCELLED.is_match(text) { return Some(Step::Cancelled); }
    if happened(&BACK) { return Some(Step::Returned); }
    if happened(&PROBLEM) { return Some(Step::Problem); }
    if happened(&TAKEN) { return Some(Step::Delivered); }
    if happened(&PICKUP) { return Some(Step::Pickup); }
    if happened(&DELIVERED) { return Some(Step::Delivered); }
    if OUT.is_match(text) { return Some(Step::Out); }
    if PREPARED.is_match(text) { return Some(Step::Prepared); }
    if SHIPPED.is_match(text) { return Some(Step::Shipped); }
    if ORDERED.is_match(text) { return Some(Step::Ordered); }
    None
}

/// La clé de contrôle des numéros de La Poste : elle évite de prendre une référence quelconque pour un colis.
fn is_postal(n: &str) -> bool {
    let b = n.as_bytes(); let digit = |c: u8| (c.is_ascii_digit()).then(|| (c - b'0') as u32);
    if b.len() != 13 { return false; }
    if b[0].is_ascii_alphabetic() && b[1].is_ascii_alphabetic() && b[11].is_ascii_alphabetic() && b[12].is_ascii_alphabetic() {
        let Some(d) = b[2..11].iter().map(|c| digit(*c)).collect::<Option<Vec<_>>>() else { return false };
        let sum: u32 = d.iter().zip([8, 6, 4, 2, 3, 5, 9, 7]).map(|(a, w)| a * w).sum();
        return d[8] == match 11 - sum % 11 { 10 => 0, 11 => 5, x => x };
    }
    let Some(d) = b[2..].iter().map(|c| digit(*c)).collect::<Option<Vec<_>>>() else { return false };
    let sum: u32 = d[..10].iter().rev().enumerate().map(|(i, v)| if i % 2 == 0 { v * 3 } else { *v }).sum();
    b[1].is_ascii_alphabetic() && d[10] == (10 - sum % 10) % 10
}

/// Le numéro de colis et son transporteur : dans un lien officiel, puis par sa forme, puis après une étiquette « suivi » ou « colis ».
fn number(text: &str, links: &str, sender: Option<Carrier>) -> Option<(Carrier, String)> {
    re!(POSTE, r"laposte\.fr/\S*?(?:[?&]code=|suivre-vos-envois/)([0-9a-z]{11,15})\b");
    re!(CHRONO, r"chronopost\.fr/\S*?listenumeros?(?:lt)?=([0-9a-z]{13,15})\b");
    re!(MONDIAL, r"mondialrelay\.(?:fr|com)/\S*?(?:expedition|numexp|shipment|parcel)=([0-9]{8,12})\b");
    re!(DPD, r"dpd\.(?:fr|com)/\S*?(?:trace/|parcelnumber=|parcelno=|query=|parcels?/)([0-9]{12,15}[a-z]?)\b");
    re!(PRIVE, r"colisprive\.(?:com|fr)/\S*?(?:numcolis|colis|code|numero)=([0-9a-z]{10,20})\b");
    let up = |s: &str| s.replace(' ', "").to_uppercase();
    for (carrier, re) in [(Carrier::Chronopost, &CHRONO), (Carrier::Mondial, &MONDIAL), (Carrier::Dpd, &DPD), (Carrier::Prive, &PRIVE), (Carrier::Colissimo, &POSTE)] {
        if let Some(c) = re.captures(links) { return Some((carrier, up(&c[1]))); }
    }
    let named: Vec<Carrier> = Carrier::ALL.into_iter().filter(|c| c.named_in(text)).collect();
    let known = sender.or(if let [one] = named[..] { Some(one) } else { None });
    let postal = if known == Some(Carrier::Chronopost) { Carrier::Chronopost } else { Carrier::Colissimo };
    re!(FORM, r"\b(?:[0-9][a-z](?: ?[0-9]){11}|[a-z]{2}(?: ?[0-9]){9} ?[a-z]{2})\b");
    if let Some(m) = FORM.find_iter(text).map(|m| up(m.as_str())).find(|n| is_postal(n)) { return Some((postal, m)); }
    re!(LABEL, r"\b(?:suivi|colis|expedition|envoi|tracking|parcel|shipment)\b[^0-9]{0,40}?\b([0-9a-z]{8,20})\b");
    let digits = |s: &str| s.bytes().filter(u8::is_ascii_digit).count();
    let carrier = known?;
    LABEL.captures_iter(text).map(|c| c[1].to_string()).find(|s| match carrier {
        Carrier::Colissimo | Carrier::Chronopost => (13..=15).contains(&s.len()) && digits(s) >= 9,
        Carrier::Mondial => matches!(s.len(), 8 | 10 | 12) && digits(s) == s.len(),
        Carrier::Dpd => matches!(s.len(), 14 | 15) && digits(s) >= 14,
        Carrier::Prive => (12..=17).contains(&s.len()) && digits(s) >= 8,
    }).map(|n| (carrier, up(&n)))
}

fn order(text: &str) -> Option<String> {
    re!(ORDER, r"\b(?:commande|order)\b(?: |:|#|n°|n[o.]? |numero|number|no\.|ref\.?|reference|est|is)*([0-9a-z][0-9a-z-]{4,24})\b");
    ORDER.captures_iter(text).map(|c| c[1].to_uppercase()).find(|s| s.bytes().filter(u8::is_ascii_digit).count() >= 4)
}

pub(crate) fn capital(text: &str) -> String { text.split(' ').map(|w| { let mut c = w.chars(); c.next().map_or(String::new(), |f| f.to_uppercase().collect::<String>() + c.as_str()) }).collect::<Vec<_>>().join(" ") }

enum Reading { Nothing, Doubtful, Found(Found) }

fn analyse(mail: &Mail) -> Reading {
    re!(FROM, r"^(.*?)<?([^<>\s@]+)@([^<>\s@]+)>?\s*$");
    let Some(from) = FROM.captures(mail.from.trim()) else { return Reading::Nothing };
    let (shown, domain) = (from[1].trim().trim_matches('"').trim().to_string(), from[3].to_ascii_lowercase());
    let (subject, text) = (plain(&mail.subject), plain(&mail.text));
    let sender = Carrier::of_domain(&domain);
    // Un mail qui se présente comme un transporteur sans venir de chez lui : il est compté, jamais suivi.
    re!(LURE, r"\bla ?poste\b|\bcolissimo\b|\bchronopost\b|\bmondial ?relay\b|\bdpd\b|\bcolis ?prive\b");
    if sender.is_none() && LURE.is_match(&plain(&shown)) { return Reading::Doubtful; }
    re!(ADS, r"[0-9] ?%|\bpromo|\bsoldes?\b|offerte?s?\b|gratuite?s?\b|newsletter|votre avis|\bavis sur|donnez|evaluez|notez|\bfacture|parrain|abonnement|\bremboursement|\breview\b|\brate\b|your feedback");
    re!(OTHER, r"(^|[.@-])(ubereats|uber|deliveroo|justeat|just-eat|toogoodtogo|doctolib|sncf|booking|airbnb)\.");
    if (sender.is_none() && ADS.is_match(&subject)) || OTHER.is_match(&domain) { return Reading::Nothing; }
    let start: String = text.chars().take(900).collect();
    let Some(step) = step_of(&subject, true).or_else(|| step_of(&start, false)) else { return Reading::Nothing };
    let (all, links) = (format!("{subject} . {text}"), links(mail));
    let found = number(&all, &links, sender);
    let order = order(&all);
    // Sans numéro, une simple mention de livraison ne suffit pas à créer un suivi.
    if sender.is_none() && found.is_none() && order.is_none() && step_of(&subject, true).is_none() { return Reading::Nothing; }
    re!(ZIP, r"mondialrelay\S*?(?:codepostal|zipcode|cp)=([0-9]{5})\b");
    re!(FOR, r"(?:de la part de|expedie par|envoye par|commande chez|colis de chez|expediteur ?:) ?([a-z0-9][a-z0-9&'. -]{1,28}?)(?: est| a | sera| vous| arrive|,|!|\. |\.$|$)");
    re!(NOISE, r"(?i)\s*(\||-|–|:|via)\s.*$|^(no-?reply|ne pas repondre|service client|info|contact|commandes?)$");
    let merchant = if sender.is_some() { FOR.captures(&all).map(|c| capital(c[1].trim())) } else {
        let name = NOISE.replace(&shown, "").trim().to_string();
        let labels: Vec<&str> = domain.split('.').collect();
        Some(if name.chars().count() >= 2 { name.chars().take(40).collect() } else { capital(labels[labels.len().saturating_sub(2)]) })
    };
    let one = { let named: Vec<Carrier> = Carrier::ALL.into_iter().filter(|c| c.named_in(&all)).collect(); if let [c] = named[..] { Some(c) } else { None } };
    Reading::Found(Found { step, carrier: found.as_ref().map(|f| f.0).or(sender).or(one), number: found.map(|f| f.1), order, merchant, domain, official: sender.is_some(), zip: ZIP.captures(&links).map(|c| c[1].into()) })
}

// --- Rapprocher les mails d'un même colis ---

impl Store {
    fn place(&mut self, f: &Found, date: i64) -> Option<usize> {
        let p = &self.parcels;
        let near = |x: &Parcel| x.is_open() || date <= x.last();
        let own = |x: &Parcel| x.domain.as_deref() == Some(f.domain.as_str());
        let fits = |x: &Parcel| f.number.is_none() || x.number.is_none();
        let only = |test: &dyn Fn(&Parcel) -> bool| { let mut i = p.iter().enumerate().filter(|(_, x)| test(x)).map(|(i, _)| i); let first = i.next(); if i.next().is_some() { None } else { first } };
        let same_number = f.number.as_ref().and_then(|n| p.iter().position(|x| x.number.as_ref() == Some(n)));
        let same_order = f.order.as_ref().and_then(|o| p.iter().position(|x| x.order.as_ref() == Some(o) && (own(x) || f.official || x.domain.is_none()) && (fits(x) || x.number == f.number)));
        if let (Some(a), Some(b)) = (same_number, same_order) {
            // La commande et le colis étaient suivis à part : ce mail montre que c'est le même.
            if a != b { let x = self.parcels.remove(b); let a = if b < a { a - 1 } else { a }; let y = &mut self.parcels[a];
                y.events.extend(x.events); y.order = x.order.or(y.order.take()); y.merchant = x.merchant.or(y.merchant.take()); y.domain = x.domain.or(y.domain.take()); y.done |= x.done; return Some(a); }
        }
        if same_number.or(same_order).is_some() { return same_number.or(same_order); }
        if f.official {
            if let Some(m) = f.merchant.as_ref().map(|m| plain(m)) { if let Some(i) = only(&|x| near(x) && fits(x) && x.merchant.as_ref().is_some_and(|n| { let n = plain(n); n.contains(&m) || m.contains(&n) })) { return Some(i); } }
            // Un mail du transporteur sans numéro : seulement s'il n'y a pas d'hésitation.
            return if f.number.is_none() { only(&|x| near(x) && x.carrier.is_some() && x.carrier == f.carrier) } else { None };
        }
        only(&|x| near(x) && own(x) && fits(x) && (f.order.is_none() || x.order.is_none()))
    }

    fn take(&mut self, f: Found, mail: &Mail) {
        let i = self.place(&f, mail.date).unwrap_or_else(|| {
            self.next += 1;
            self.parcels.push(Parcel { id: self.next.to_string(), merchant: None, domain: None, carrier: None, number: None, order: None, zip: None, mail: mail.key.clone(), events: vec![], live: None, done: false });
            self.parcels.len() - 1
        });
        let p = &mut self.parcels[i];
        if mail.date >= p.events.iter().map(|e| e.0).max().unwrap_or(0) { p.mail = mail.key.clone(); }
        if !p.events.contains(&(mail.date, f.step)) { p.events.push((mail.date, f.step)); }
        if f.number.is_some() { p.number = f.number; p.carrier = f.carrier; } else if p.carrier.is_none() { p.carrier = f.carrier; }
        if p.order.is_none() { p.order = f.order; }
        if p.zip.is_none() { p.zip = f.zip; }
        // Le nom donné par le marchand l'emporte sur celui que cite le transporteur.
        if !f.official { p.merchant = f.merchant; p.domain = Some(f.domain); } else if p.merchant.is_none() { p.merchant = f.merchant; }
    }

    fn learn(&mut self, mut mails: Vec<Mail>) {
        mails.sort_by_key(|m| m.date);
        for m in mails {
            if self.seen.iter().any(|s| s.0 == m.key) { continue; }
            match analyse(&m) { Reading::Nothing => {} Reading::Doubtful => self.doubtful.push(m.date), Reading::Found(f) => self.take(f, &m) }
            self.seen.push((m.key, m.date));
        }
    }

    /// Ne garde que l'utile : rien au-delà de soixante jours sans nouvelle.
    fn tidy(&mut self, now: i64) {
        self.seen.retain(|s| s.1 > now - (WINDOW + 5) * DAY);
        self.doubtful.retain(|d| *d > now - 7 * DAY);
        self.parcels.retain(|p| p.last() > now - KEPT * DAY);
    }

    /// Les numéros à demander à La Poste.
    fn tracked(&self) -> Vec<String> {
        self.parcels.iter().filter(|p| p.is_open() && p.carrier.is_some_and(Carrier::is_live)).filter_map(|p| p.number.clone()).filter(|n| n.bytes().all(|b| b.is_ascii_alphanumeric())).take(30).collect()
    }

    fn view(&self, now: i64) -> Vec<serde_json::Value> {
        let mut list: Vec<(&Parcel, Step, i64)> = self.parcels.iter().filter(|p| !p.done).map(|p| { let (s, d) = p.now(); (p, s, d) })
            .filter(|(p, s, d)| if s.is_final() { *d > now - DAY } else { p.last() > now - SHOWN * DAY }).collect();
        let order = |s: Step| match s { Step::Pickup => 0, Step::Out => 1, Step::Problem => 2, Step::Shipped => 3, Step::Prepared => 4, Step::Ordered => 5, _ => 6 };
        list.sort_by_key(|(_, s, d)| (order(*s), -d));
        list.into_iter().map(|(p, step, date)| serde_json::json!({
            "id": p.id, "merchant": p.merchant.clone().unwrap_or_else(|| p.carrier.map_or("Colis".into(), |c| format!("Colis {}", c.name()))), "carrier": p.carrier.map(Carrier::name),
            "number": p.number, "step": step, "date": date, "label": p.live.as_ref().filter(|l| l.date == date).map(|l| l.label.clone()), "isLive": p.live.is_some(), "isTracked": p.number.is_some(),
        })).collect()
    }
}

// --- La Poste ---

/// « 2026-12-28T09:12:00+01:00 » ou « …Z », en secondes.
fn seconds(iso: &str) -> Option<i64> {
    let n = |a: usize, b: usize| iso.get(a..b)?.parse::<i64>().ok();
    let (y, m, d, h, mi, s) = (n(0, 4)?, n(5, 7)?, n(8, 10)?, n(11, 13)?, n(14, 16)?, n(17, 19).unwrap_or(0));
    let (y2, m2) = if m <= 2 { (y - 1, m + 9) } else { (y, m - 3) };
    let era = y2.div_euclid(400); let yoe = y2 - era * 400; let doy = (153 * m2 + 2) / 5 + d - 1; let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468;
    let tail = &iso[19.min(iso.len())..];
    let shift = tail.rfind(['+', '-']).and_then(|i| { let z = &tail[i + 1..]; let v = z.get(0..2)?.parse::<i64>().ok()? * 3600 + z.get(z.len().checked_sub(2)?..)?.parse::<i64>().ok()? * 60; Some(if tail.as_bytes()[i] == b'-' { -v } else { v }) }).unwrap_or(0);
    Some(days * DAY + h * 3600 + mi * 60 + s - shift)
}

fn live(answer: &str) -> Vec<(String, Live)> {
    let Ok(value) = serde_json::from_str::<serde_json::Value>(answer) else { return vec![] };
    let list = match value { serde_json::Value::Array(l) => l, one => vec![one] };
    list.iter().filter_map(|x| {
        let ship = &x["shipment"];
        let (date, event) = ship["event"].as_array()?.iter().filter_map(|e| Some((seconds(e["date"].as_str()?)?, e))).max_by_key(|e| e.0)?;
        let code = event["code"].as_str()?;
        let step = match code { "DR1" => Step::Prepared, "MD2" => Step::Out, "AG1" => Step::Pickup, "RE1" => Step::Returned, "PB1" | "ND1" => Step::Problem, c if c.starts_with("DI") => Step::Delivered, _ => Step::Shipped };
        Some((ship["idShip"].as_str()?.to_uppercase(), Live { step, label: event["label"].as_str().unwrap_or("").split_whitespace().collect::<Vec<_>>().join(" ").chars().take(200).collect(), date }))
    }).collect()
}

const SERVICE: &str = "SYNAPSE Colis";
/// La clé est rangée dans le trousseau par l'outil d'Apple. Elle passe par son entrée, jamais par la ligne de commande, visible des autres programmes.
fn keep_key(service: &str, key: &str) -> Result<(), String> {
    let _ = Command::new("/usr/bin/security").args(["delete-generic-password", "-a", "laposte", "-s", service]).stdout(Stdio::null()).stderr(Stdio::null()).status();
    if key.is_empty() { return Ok(()); }
    if key.len() > 200 || key.len() < 16 || !key.bytes().all(|b| b.is_ascii_alphanumeric() || b"+/=_-".contains(&b)) { return Err("Cette clé n'a pas la forme attendue. Copiez-la depuis le site de La Poste.".into()); }
    feed("/usr/bin/security", &["-i"], &format!("add-generic-password -a laposte -s \"{service}\" -w \"{key}\"\n"), 15);
    if read_key(service).as_deref() == Some(key) { Ok(()) } else { Err("Le trousseau a refusé la clé.".into()) }
}
fn read_key(service: &str) -> Option<String> {
    let out = Command::new("/usr/bin/security").args(["find-generic-password", "-a", "laposte", "-s", service, "-w"]).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    let key = String::from_utf8(out.stdout).ok()?.trim().to_string();
    (out.status.success() && !key.is_empty()).then_some(key)
}

/// Lance un programme, lui donne `input`, et l'arrête s'il dépasse `limit` secondes.
pub(crate) fn feed(program: &str, args: &[&str], input: &str, limit: u64) -> Option<Vec<u8>> {
    let mut child = Command::new(program).args(args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    let (mut stdin, mut stdout, text) = (child.stdin.take()?, child.stdout.take()?, input.to_string());
    let writer = std::thread::spawn(move || { let _ = stdin.write_all(text.as_bytes()); });
    let reader = std::thread::spawn(move || { let mut v = Vec::new(); let _ = stdout.read_to_end(&mut v); v });
    let start = std::time::Instant::now();
    let done = loop {
        match child.try_wait() { Ok(Some(s)) => break s.success(), Ok(None) if start.elapsed() < Duration::from_secs(limit) => std::thread::sleep(Duration::from_millis(40)), _ => { let _ = child.kill(); let _ = child.wait(); break false; } }
    };
    let _ = writer.join(); let out = reader.join().ok()?;
    done.then_some(out)
}

/// Demande l'état des colis. Seuls les numéros sont envoyés.
fn ask_poste(key: &str, numbers: &[String]) -> Result<Vec<(String, Live)>, &'static str> {
    let mut all = vec![];
    for group in numbers.chunks(10) {
        let config = format!("url = \"https://api.laposte.fr/suivi/v2/idships/{}?lang=fr_FR\"\nheader = \"Accept: application/json\"\nheader = \"X-Okapi-Key: {key}\"\nheader = \"X-Forwarded-For: 123.123.123.123\"\nproto = \"=https\"\nsilent\nmax-time = 15\nmax-filesize = 2000000\nwrite-out = \"\\n%{{http_code}}\"\n", group.join(","));
        let out = feed("/usr/bin/curl", &["-q", "--config", "-"], &config, 20).ok_or("La Poste ne répond pas.")?;
        let text = String::from_utf8_lossy(&out); let (body, code) = text.rsplit_once('\n').unwrap_or((&text, ""));
        match code { "401" | "403" => return Err("La Poste refuse la clé. Vérifiez-la dans les réglages des widgets."), "429" => return Err("Limite de La Poste atteinte. Nouvel essai plus tard."), c if c.starts_with('5') || c.is_empty() => return Err("La Poste ne répond pas."), _ => all.extend(live(body)) }
    }
    Ok(all)
}

// --- Le fichier et les commandes ---

fn path(app: &AppHandle) -> Result<PathBuf, String> { Ok(app.path().data_dir().map_err(|e| e.to_string())?.join("Synapse").join("colis.json")) }
fn load(file: &PathBuf) -> Store { fs::read_to_string(file).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default() }
/// Écrit en deux temps, lisible par vous seul.
pub(crate) fn save<T: Serialize>(file: &PathBuf, store: &T) -> Result<(), String> {
    let run = || -> std::io::Result<()> {
        if let Some(d) = file.parent() { fs::create_dir_all(d)?; }
        let draft = file.with_extension("tmp"); let _ = fs::remove_file(&draft);
        let mut options = fs::OpenOptions::new(); options.write(true).create_new(true);
        #[cfg(unix)] { use std::os::unix::fs::OpenOptionsExt; options.mode(0o600); }
        let mut f = options.open(&draft)?; f.write_all(&serde_json::to_vec(store)?)?; f.sync_all()?;
        fs::rename(&draft, file)
    };
    run().map_err(|e| format!("L'enregistrement n'a pas abouti : {e}"))
}
/// Relit le fichier, le change, l'enregistre. Deux demandes en même temps ne s'écrasent pas.
fn change<T>(file: &PathBuf, work: impl FnOnce(&mut Store) -> T) -> Result<T, String> {
    let _one = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut store = load(file); let out = work(&mut store); save(file, &store)?; Ok(out)
}
pub(crate) fn now() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64) }

#[derive(Deserialize, Default)]
struct Inbox { messages: Vec<Mail>, seen: Vec<(String, i64)>, more: bool, #[serde(default)] failed: usize }

/// Lit les mails dont l'objet ou l'expéditeur convient. `files` : les noms des pièces jointes, à la place du mail brut.
pub(crate) fn read_mail<T: serde::de::DeserializeOwned>(seen: &[(String, i64)], days: i64, subjects: &str, senders: &str, files: bool) -> Option<T> {
    let params = serde_json::json!({ "days": days, "seen": seen.iter().map(|s| &s.0).collect::<Vec<_>>(), "subjects": subjects, "senders": senders, "files": files, "limit": 80, "seconds": 45 });
    let script = include_str!("../mac/colis.js").replace("__PARAMS__", &params.to_string());
    serde_json::from_slice(&feed("/usr/bin/osascript", &["-l", "JavaScript", "-"], &script, 150)?).ok()
}

/// L'accès à Mail : « ok », « ask », « denied », « closed » ou « error ».
pub(crate) fn mail_access(app: &AppHandle, ask: bool, open: bool) -> Result<String, String> {
    let mut args = vec!["acces"]; if ask { args.push("--demander"); } if open { args.push("--ouvrir"); }
    let access = crate::module::ask(app, "synapse-mac", &args, ask)?;
    Ok(serde_json::from_slice::<serde_json::Value>(&access).ok().and_then(|v| v["state"].as_str().map(String::from)).unwrap_or("error".into()))
}

#[tauri::command(async)]
pub fn colis_glance(app: AppHandle, ask: bool, open: bool) -> Result<serde_json::Value, String> {
    let file = path(&app)?;
    // Lire le contenu de mails demande un accord à part, même si le widget Mail est déjà autorisé.
    if ask { change(&file, |s| s.on = true)?; }
    let store = load(&file);
    if !store.on { return Ok(serde_json::json!({ "state": "ask", "parcels": [] })); }
    let mut state = mail_access(&app, ask, open)?;
    let (mut more, mut notice) = (false, None);
    if state == "ok" {
        match read_mail::<Inbox>(&store.seen, WINDOW, SUBJECTS, SENDERS, false) {
            Some(read) => {
                more = read.more;
                // Un échec de lecture se dit : il ne doit pas passer pour « aucun colis ».
                if read.failed > 0 { notice = Some("Certains mails n'ont pas pu être lus."); if read.messages.is_empty() { state = "error".into(); } }
                change(&file, |s| { s.learn(read.messages); for x in read.seen { if !s.seen.iter().any(|y| y.0 == x.0) { s.seen.push(x); } } s.tidy(now()); })?; }
            None => state = "error".into(),
        }
    }
    let key = read_key(SERVICE); let numbers = load(&file).tracked();
    if let (Some(key), false) = (&key, numbers.is_empty()) {
        match ask_poste(key, &numbers) {
            Ok(found) => change(&file, |s| for (n, l) in found { if let Some(p) = s.parcels.iter_mut().find(|p| p.number.as_ref() == Some(&n)) { p.live = Some(l); } })?,
            Err(e) => notice = Some(e),
        }
    }
    let store = load(&file);
    Ok(serde_json::json!({ "state": state, "parcels": store.view(now()), "doubtful": store.doubtful.len(), "hasKey": key.is_some(), "notice": notice, "more": more }))
}

/// « Reçu » : l'utilisateur classe un colis lui-même. Réversible.
#[tauri::command(async)]
pub fn colis_done(app: AppHandle, id: String, done: bool) -> Result<(), String> { change(&path(&app)?, |s| for p in &mut s.parcels { if p.id == id { p.done = done; } }) }

/// La page officielle, et le numéro à copier quand le site demande de le saisir.
fn page(p: &Parcel) -> Option<(String, bool)> {
    let n = p.number.as_ref().filter(|n| n.bytes().all(|b| b.is_ascii_alphanumeric()))?;
    Some(match p.carrier? {
        Carrier::Colissimo => (format!("https://www.laposte.fr/outils/suivre-vos-envois?code={n}"), false),
        Carrier::Chronopost => (format!("https://www.chronopost.fr/tracking-no-cms/suivi-page?listeNumerosLT={n}"), false),
        Carrier::Dpd => (format!("https://trace.dpd.fr/fr/trace/{n}"), false),
        Carrier::Mondial => match p.zip.as_ref().filter(|z| z.len() == 5 && z.bytes().all(|b| b.is_ascii_digit())) { Some(z) => (format!("https://www.mondialrelay.fr/suivi-de-colis/?numeroExpedition={n}&codePostal={z}"), false), None => ("https://www.mondialrelay.fr/suivi-de-colis/".into(), true) },
        Carrier::Prive => ("https://colisprive.fr/".into(), true),
    })
}
/// Ouvre la page de suivi, sinon le mail d'origine. Rend vrai si le numéro vient d'être copié.
#[tauri::command(async)]
pub fn colis_open(app: AppHandle, id: String) -> Result<bool, String> {
    let store = load(&path(&app)?); let p = store.parcels.iter().find(|p| p.id == id).ok_or("Ce colis n'est plus suivi.")?;
    let Some((link, copy)) = page(p) else { return crate::widgets::open_mail(p.mail.clone()).map(|_| false) };
    if copy { crate::ia::copy_text(p.number.clone().unwrap_or_default())?; }
    crate::widgets::open_article(link).map(|_| copy)
}

#[tauri::command(async)]
pub fn colis_key(key: String) -> Result<(), String> { keep_key(SERVICE, key.trim()) }
#[tauri::command(async)]
pub fn colis_has_key() -> bool { read_key(SERVICE).is_some() }
/// Oublie tout : le suivi, les mails déjà lus, l'accord et la clé.
#[tauri::command(async)]
pub fn colis_forget(app: AppHandle) -> Result<(), String> {
    let _one = LOCK.lock().unwrap_or_else(|e| e.into_inner()); let file = path(&app)?;
    if file.exists() { fs::remove_file(&file).map_err(|e| e.to_string())?; }
    keep_key(SERVICE, "")
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: i64 = 1_798_000_000;
    fn mail(key: &str, days: i64, from: &str, subject: &str, text: &str) -> Mail { Mail { key: key.into(), date: T + days * DAY, from: from.into(), subject: subject.into(), text: text.into(), source: String::new() } }
    fn found(from: &str, subject: &str, text: &str) -> Found { match analyse(&mail("k", 0, from, subject, text)) { Reading::Found(f) => f, _ => panic!("rien trouvé : {subject}") } }
    fn step(subject: &str) -> Option<Step> { step_of(&plain(subject), true) }
    const SHOP: &str = "Boutique Fictive <commande@boutique-fictive.example>";

    #[test]
    fn steps() {
        use Step::*;
        for (s, want) in [
            ("Confirmation de votre commande n° 12345", Ordered), ("Merci pour votre commande !", Ordered), ("Nous avons bien reçu votre commande", Ordered), ("Your order has been received", Ordered),
            ("Votre commande est en cours de préparation", Prepared), ("Votre commande sera bientôt expédiée", Prepared),
            ("Votre commande a été expédiée", Shipped), ("Expédié : « Livre »", Shipped), ("Votre colis est en route", Shipped), ("Votre colis sera livré demain", Shipped), ("Votre colis est entre nos mains", Shipped), ("Your package has shipped", Shipped), ("Votre colis a été remis à Colissimo", Shipped),
            ("Votre colis est en cours de livraison", Out), ("Votre colis sera livré aujourd'hui", Out), ("Livraison prévue aujourd’hui entre 10h et 12h", Out), ("Out for delivery", Out),
            ("Votre colis est disponible en point relais", Pickup), ("Votre colis vous attend dans votre Locker", Pickup), ("Votre colis a été livré dans votre Point Relais®", Pickup), ("Votre colis est arrivé dans votre bureau de poste", Pickup),
            ("Votre colis a été livré", Delivered), ("Livré : votre colis", Delivered), ("Votre commande a bien été livrée", Delivered), ("Vous avez bien récupéré votre colis en Point Relais", Delivered), ("Your order has been delivered", Delivered),
            ("Votre colis n'a pas pu être livré", Problem), ("Votre livraison est retardée", Problem), ("Votre colis est retourné à l'expéditeur", Returned), ("Votre commande a été annulée", Cancelled),
        ] { assert_eq!(step(s), Some(want), "{s}"); }
        for s in ["Compte rendu de la réunion", "Livre d'or de l'association", "Le programme de janvier"] { assert_eq!(step(s), None, "{s}"); }
        // Une promesse n'est pas une livraison.
        assert_ne!(step_of("une fois que votre colis a ete livre, donnez des nouvelles", false), Some(Delivered));
        assert_ne!(step_of("il sera disponible en point relais", false), Some(Pickup));
    }

    #[test]
    fn numbers() {
        assert!(is_postal("6M17554710224")); assert!(is_postal("6A18987970674")); assert!(is_postal("RR473124829GB")); assert!(!is_postal("RR473124828GB")); assert!(!is_postal("6M17554710225")); assert!(!is_postal("BONJOUR123456"));
        let f = found("La Poste - Colissimo <noreply@notif-colissimo-laposte.info>", "Votre colis est en route", "Votre Colissimo n° 6M 1755 4710 224 expédié par Boutique Fictive sera livré demain.");
        assert_eq!((f.carrier, f.number.as_deref(), f.merchant.as_deref()), (Some(Carrier::Colissimo), Some("6M17554710224"), Some("Boutique Fictive")));
        let f = found(SHOP, "Votre commande a été expédiée", "Commande n° AB-12345. Transporteur : Mondial Relay. Numéro de suivi : 12345678");
        assert_eq!((f.carrier, f.number.as_deref(), f.order.as_deref()), (Some(Carrier::Mondial), Some("12345678"), Some("AB-12345")));
        let f = found(SHOP, "Votre colis est parti", "Livraison par DPD, votre numéro de colis est le 01234567890123.");
        assert_eq!((f.carrier, f.number.as_deref()), (Some(Carrier::Dpd), Some("01234567890123")));
        let f = found("Colis Privé <info@colisprive.com>", "Votre colis est en cours de livraison", "Colis n° 560000012345 de la part de Magasin Fictif.");
        assert_eq!((f.carrier, f.number.as_deref()), (Some(Carrier::Prive), Some("560000012345")));
        // Un téléphone ou une référence sans transporteur connu ne devient pas un numéro de colis.
        assert_eq!(found(SHOP, "Votre commande a été expédiée", "Commande 998877. Suivi disponible au 0102030405").number, None);
    }

    #[test]
    fn hidden_links() {
        let body = "<a href=\"https://clic.example/r?u=https%3A%2F%2Fwww.mondialrelay.fr%2Fsuivi-de-colis%3FnumeroExpedition%3D87654321%26codePostal%3D75001\">Suivre</a>";
        let coded: String = { let t = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"; body.as_bytes().chunks(3).map(|c| { let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32; (0..4).map(|i| if i <= c.len() { t[(n >> (18 - 6 * i) & 63) as usize] as char } else { '=' }).collect::<String>() }).collect() };
        let mut m = mail("k", 0, SHOP, "Votre colis est en route", "Suivre mon colis");
        m.source = format!("From: x\r\nContent-Type: multipart/alternative;\r\n boundary=\"AbC\"\r\n\r\n--AbC\r\nContent-Type: text/plain\r\n\r\nSuivre\r\n--AbC\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n{coded}\r\n--AbC--\r\n");
        let Reading::Found(f) = analyse(&m) else { panic!() };
        assert_eq!((f.carrier, f.number.as_deref(), f.zip.as_deref()), (Some(Carrier::Mondial), Some("87654321"), Some("75001")));
        m.source = "Content-Type: text/html\nContent-Transfer-Encoding: quoted-printable\n\n<a href=3D\"https://www.laposte.fr/outils/suivre-vos-envois?code=3D6A1898=\n7970674\">Suivre</a>".into();
        let Reading::Found(f) = analyse(&m) else { panic!() }; assert_eq!(f.number.as_deref(), Some("6A18987970674"));
        for bad in ["", "x", "Content-Type: multipart/mixed\n\n--", "Content-Type: text/html\nContent-Transfer-Encoding: base64\n\n%%=é"] { parts(bad, 0); }
    }

    #[test]
    fn lures_and_noise() {
        let read = |f: &str, s: &str| analyse(&mail("k", 0, f, s, "Payez 1,99 € pour le colis 6M17554710224 https://www.laposte.fr.piege.example/?code=6M17554710224"));
        assert!(matches!(read("Colissimo <info@colissimo-livraison.example>", "Votre colis est en attente"), Reading::Doubtful));
        assert!(matches!(read("La Poste <a@laposte.fr.piege.example>", "Votre colis n'a pas pu être livré"), Reading::Doubtful));
        assert!(matches!(read("DPD <x@laposte.net>", "Votre colis est disponible"), Reading::Doubtful));
        for s in ["Livraison gratuite ce week-end", "-20 % sur votre prochaine commande", "Donnez votre avis sur votre commande", "Votre facture"] { assert!(matches!(analyse(&mail("k", 0, SHOP, s, "")), Reading::Nothing), "{s}"); }
        assert!(matches!(analyse(&mail("k", 0, "Repas <a@ubereats.com>", "Votre commande est en route", "")), Reading::Nothing));
    }

    #[test]
    fn harder_mails() {
        for (s, want) in [
            ("Expédition de votre commande 123456", Step::Shipped), ("Votre colis Boutique Fictive arrive demain", Step::Shipped), ("Livraison effectuée", Step::Delivered), ("Votre commande n°123456 est prête à être retirée en magasin", Step::Pickup),
            ("Rappel : votre colis vous attend en consigne Pickup", Step::Pickup), ("Commande confirmée #123456", Step::Ordered), ("Le livreur est en route avec votre colis", Step::Out), ("Bonne nouvelle, votre commande est partie !", Step::Shipped), ("Votre colis a été distribué", Step::Delivered),
            ("Vos colis ont été livrés", Step::Delivered), ("Suivi : votre colis est pris en charge", Step::Shipped), ("Votre colis sera livré en Point Relais", Step::Shipped),
        ] { assert_eq!(step(s), Some(want), "{s}"); }
        // Le corps d'une confirmation cite souvent les étapes à venir : l'objet décide.
        let f = found(SHOP, "Confirmation de votre commande 445566", "Vous recevrez un mail quand votre colis sera expédié. Livraison : Mondial Relay ou Colissimo.");
        assert_eq!((f.step, f.carrier, f.number), (Step::Ordered, None, None));
        // Un marchand qui nomme plusieurs transporteurs en bas de page.
        let f = found(SHOP, "Votre commande est en route", "Numéro de suivi 12345678. Nous livrons par Colissimo, Mondial Relay et DPD."); assert_eq!(f.number, None);
        // Un transporteur dont le mail ne dit rien d'un colis.
        assert!(matches!(analyse(&mail("k", 0, "La Poste <info@laposte.fr>", "Vos nouveaux timbres", "")), Reading::Nothing));
        // Un long mail ne ralentit pas l'analyse.
        let start = std::time::Instant::now(); let _ = analyse(&mail("k", 0, SHOP, "Votre colis est en route", &"commande colis livré demain 123456 ".repeat(600))); assert!(start.elapsed().as_secs() < 4);
    }

    fn story() -> Vec<Mail> {
        vec![
            mail("1", 0, SHOP, "Confirmation de votre commande n° 554433", ""),
            mail("2", 2, SHOP, "Votre commande 554433 a été expédiée", "Colissimo, numéro de suivi 6M17554710224"),
            mail("3", 3, "La Poste - Colissimo <noreply@notif-colissimo-laposte.info>", "Votre colis est en cours de livraison", "Colis 6M17554710224"),
            mail("4", 1, "Autre Magasin <a@autre.example>", "Merci pour votre commande 777888", ""),
            mail("5", 4, "Autre Magasin <a@autre.example>", "Votre commande est en route", "Mondial Relay, colis 12345678"),
            mail("6", 5, "Mondial Relay <noreply@mondialrelay.fr>", "Votre colis est disponible en Point Relais", "Colis 12345678"),
        ]
    }

    #[test]
    fn one_line_per_parcel_whatever_the_order() {
        let mut turned = story(); turned.reverse();
        for batches in [vec![story()], story().into_iter().map(|m| vec![m]).collect(), turned.into_iter().map(|m| vec![m]).collect::<Vec<_>>()] {
            let mut s = Store::default(); for b in batches { s.learn(b); }
            let got: Vec<_> = s.view(T + 5 * DAY).iter().map(|v| (v["merchant"].as_str().unwrap().to_string(), v["step"].as_str().unwrap().to_string(), v["carrier"].as_str().unwrap().to_string())).collect();
            assert_eq!(got, [("Autre Magasin".into(), "pickup".into(), "Mondial Relay".into()), ("Boutique Fictive".into(), "out".into(), "Colissimo".into())]);
            assert_eq!(s.parcels.iter().filter(|p| p.order.is_some()).count(), 2);
            s.learn(story()); assert_eq!(s.parcels.len(), 2, "un mail déjà lu ne compte pas deux fois");
        }
    }

    #[test]
    fn delivered_leaves_the_list() {
        let mut s = Store::default(); s.learn(story());
        s.learn(vec![mail("7", 6, SHOP, "Votre commande 554433 a été livrée", "")]);
        let steps = |s: &Store, d| s.view(T + d * DAY).iter().map(|v| v["step"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        assert_eq!(steps(&s, 6), ["pickup", "delivered"]); assert_eq!(steps(&s, 8), ["pickup"]);
        // Une nouvelle commande chez le même marchand n'est pas confondue avec l'ancienne.
        s.learn(vec![mail("8", 9, SHOP, "Merci pour votre commande 990011", "")]); assert_eq!(steps(&s, 9), ["pickup", "ordered"]);
        s.parcels.iter_mut().for_each(|p| p.done = true); assert!(s.view(T + 9 * DAY).is_empty());
        s.tidy(T + 80 * DAY); assert!(s.parcels.is_empty() && s.seen.is_empty());
    }

    #[test]
    fn two_parcels_for_one_order() {
        let mut s = Store::default();
        s.learn(vec![mail("1", 0, SHOP, "Votre commande 554433 a été expédiée", "Colissimo 6M17554710224"), mail("2", 0, SHOP, "Votre commande 554433 a été expédiée", "Colissimo 6A18987970674")]);
        assert_eq!(s.parcels.len(), 2);
    }

    #[test]
    fn answers_of_la_poste() {
        let one = |code: &str, date: &str| format!(r#"{{"lang":"fr_FR","returnCode":200,"shipment":{{"idShip":"6M17554710224","isFinal":false,"event":[{{"code":"DR1","label":"Déclaré","date":"2026-12-26T09:00:00+01:00"}},{{"code":"{code}","label":"Votre colis  avance.","date":"{date}"}}]}}}}"#);
        for (code, step) in [("PC1", Step::Shipped), ("ET1", Step::Shipped), ("MD2", Step::Out), ("AG1", Step::Pickup), ("PB1", Step::Problem), ("RE1", Step::Returned), ("DI1", Step::Delivered)] {
            assert_eq!(live(&one(code, "2026-12-28T10:00:00+01:00")), [("6M17554710224".to_string(), Live { step, label: "Votre colis avance.".into(), date: 1_798_448_400 })]);
        }
        assert_eq!(live(&format!("[{},{}]", one("DI1", "2026-12-28T09:00:00Z"), r#"{"returnCode":404,"returnMessage":"inconnu","idShip":"X"}"#)).len(), 1);
        for bad in ["", "null", "[]", "{}", "<html>", r#"{"shipment":{"event":[{"date":"é"}]}}"#] { assert!(live(bad).is_empty()); }
        assert_eq!(seconds("1970-01-02T01:00:00+01:00"), Some(DAY)); assert_eq!(seconds("2024-02-29T00:00:00-02:30"), Some(1_709_173_800));
        let mut s = Store::default(); s.learn(story()); assert_eq!(s.tracked(), ["6M17554710224"]);
        s.parcels.iter_mut().find(|p| p.number.as_deref() == Some("6M17554710224")).unwrap().live = Some(Live { step: Step::Delivered, label: "Distribué".into(), date: T + 4 * DAY });
        assert!(s.tracked().is_empty()); assert_eq!(s.view(T + 6 * DAY).len(), 1);
    }

    #[test]
    fn official_pages_only() {
        let mut s = Store::default(); s.learn(story());
        let of = |s: &Store, n: &str| page(s.parcels.iter().find(|p| p.number.as_deref() == Some(n)).unwrap());
        assert_eq!(of(&s, "6M17554710224").unwrap().0, "https://www.laposte.fr/outils/suivre-vos-envois?code=6M17554710224"); assert!(of(&s, "12345678").unwrap().1);
        s.parcels[0].number = Some("a&b=/../".into()); assert!(page(&s.parcels[0]).is_none());
    }

    #[test]
    fn the_file_is_private_and_survives_damage() {
        let dir = std::env::temp_dir().join(format!("synapse-colis-{}", std::process::id())); let file = dir.join("colis.json");
        change(&file, |s| { s.on = true; s.learn(story()); }).unwrap(); let s = load(&file); assert!(s.on && s.parcels.len() == 2);
        #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; assert_eq!(fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o600); }
        fs::write(&file, "{abîmé").unwrap(); assert!(!load(&file).on); fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_script_receives_its_settings() {
        assert_eq!(include_str!("../mac/colis.js").matches("__PARAMS__").count(), 1);
        assert_eq!(feed("/bin/cat", &[], "é", 5).unwrap(), "é".as_bytes()); assert!(feed("/bin/sleep", &["5"], "", 1).is_none());
        assert!(keep_key("SYNAPSE Essai", "abc\" -A").is_err());
    }

    /// Le vrai trousseau, sur le Mac de GitHub, avec une fausse clé.
    #[cfg(target_os = "macos")]
    #[test]
    fn the_keychain_keeps_the_key() {
        keep_key("SYNAPSE Essai", "FausseCle0123456789+/=").unwrap(); keep_key("SYNAPSE Essai", "AutreFausseCle0123456789").unwrap();
        assert_eq!(read_key("SYNAPSE Essai").as_deref(), Some("AutreFausseCle0123456789")); keep_key("SYNAPSE Essai", "").unwrap(); assert_eq!(read_key("SYNAPSE Essai"), None);
    }
}
