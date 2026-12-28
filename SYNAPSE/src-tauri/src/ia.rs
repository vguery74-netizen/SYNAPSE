//! Le lien avec le module d'IA (ia/main.swift), un petit programme livré dans l'app.
//! Le texte passe par son entrée standard : il n'est ni écrit sur le disque, ni gardé, ni visible dans la liste des processus.
use std::{io::{BufRead, BufReader, Write}, process::{Child, Command, Stdio}, sync::Mutex};
use tauri::{ipc::Channel, State};

pub const LIMIT: usize = 5000;
const ACTIONS: [&str; 3] = ["resumer", "reformuler", "corriger"];

/// La demande en cours : une seule à la fois.
#[derive(Default)]
pub struct Running(Mutex<Option<Child>>);

impl Running {
    fn stop(&self) {
        if let Some(mut child) = self.0.lock().unwrap_or_else(|e| e.into_inner()).take() { let _ = child.kill(); let _ = child.wait(); }
    }
}

/// La ligne envoyée au module, ou la raison du refus.
fn request(action: &str, text: &str) -> Result<String, String> {
    if !ACTIONS.contains(&action) { return Err("Action inconnue".into()); }
    let text = text.trim();
    if text.is_empty() { return Err("Collez d'abord un texte.".into()); }
    if text.chars().count() > LIMIT { return Err(format!("Texte trop long : {LIMIT} caractères au plus.")); }
    Ok(serde_json::json!({ "action": action, "text": text }).to_string() + "\n")
}

#[tauri::command(async)]
pub fn ai_run(running: State<'_, Running>, action: String, text: String, on_line: Channel<serde_json::Value>) -> Result<(), String> {
    let line = request(&action, &text)?;
    running.stop();
    let failed = "Le module d'IA n'a pas démarré. Il demande macOS 26 ou plus récent.";
    let path = std::env::current_exe().map_err(|e| e.to_string())?.with_file_name("synapse-ia");
    let mut child = Command::new(path).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().map_err(|_| failed.to_string())?;
    let (input, output) = (child.stdin.take(), child.stdout.take());
    *running.0.lock().unwrap_or_else(|e| e.into_inner()) = Some(child);
    if let Some(mut input) = input { let _ = input.write_all(line.as_bytes()); }
    let mut ended = false;
    if let Some(output) = output {
        for line in BufReader::new(output).lines().map_while(Result::ok) {
            let Ok(value) = serde_json::from_str::<serde_json::Value>(&line) else { continue };
            ended |= value["done"].is_boolean() || value["error"].is_string();
            if on_line.send(value).is_err() { break; }
        }
    }
    // Arrêt demandé, ou module interrompu : l'interface sait distinguer les deux.
    if ended { Ok(()) } else { Err(failed.into()) }
}

#[tauri::command]
pub fn ai_stop(running: State<'_, Running>) { running.stop() }

/// Copie par l'outil du Mac : le presse-papiers du moteur web n'est pas toujours autorisé.
#[tauri::command(async)]
pub fn copy_text(text: String) -> Result<(), String> {
    let run = || -> std::io::Result<()> {
        let mut child = Command::new("/usr/bin/pbcopy").env("LC_CTYPE", "UTF-8").stdin(Stdio::piped()).spawn()?;
        if let Some(mut input) = child.stdin.take() { input.write_all(text.as_bytes())?; }
        child.wait().map(|_| ())
    };
    run().map_err(|_| "La copie a échoué".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn requests_are_checked() {
        assert!(request("supprimer", "a").is_err());
        assert!(request("resumer", "  \n ").is_err());
        assert!(request("corriger", &"é".repeat(LIMIT)).is_ok());
        assert!(request("corriger", &"é".repeat(LIMIT + 1)).is_err());
        // Un retour à la ligne ou un guillemet du texte ne coupe jamais la demande.
        let line = request("resumer", "a\n\"b\"").unwrap();
        assert_eq!(line.matches('\n').count(), 1);
        assert_eq!(serde_json::from_str::<serde_json::Value>(&line).unwrap()["text"], "a\n\"b\"");
    }
}
