//! Les petits programmes livrés dans l'app : ils lisent, répondent une ligne, et s'arrêtent.
use std::{process::{Command, Stdio}, sync::{atomic::{AtomicBool, AtomicUsize, Ordering}, Arc}, time::Duration};
use tauri::AppHandle;

/// Combien de demandes ont fait redescendre la fenêtre : elle ne remonte qu'à la dernière.
static LOWERED: AtomicUsize = AtomicUsize::new(0);

/// Interroge un module. Quand macOS peut poser une question (`may_ask`), SYNAPSE, qui couvre tout l'écran,
/// redescend si la réponse tarde, puis reprend sa place.
pub fn ask(app: &AppHandle, name: &str, args: &[&str], may_ask: bool) -> Result<Vec<u8>, String> {
    let path = std::env::current_exe().map_err(|e| e.to_string())?.with_file_name(name);
    let output = patient(app, may_ask, || Command::new(path).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output());
    Ok(output.map_err(|_| "Un module de SYNAPSE n'a pas démarré.".to_string())?.stdout)
}

/// Fait un travail pendant lequel macOS peut poser une question.
pub fn patient<T>(app: &AppHandle, may_ask: bool, work: impl FnOnce() -> T) -> T {
    let done = Arc::new(AtomicBool::new(false));
    let (watch, handle) = (done.clone(), app.clone());
    let watcher = may_ask.then(|| std::thread::spawn(move || {
        for _ in 0..15 { std::thread::sleep(Duration::from_millis(100)); if watch.load(Ordering::Relaxed) { return false; } }
        if LOWERED.fetch_add(1, Ordering::SeqCst) == 0 { crate::set_above(&handle, false); }
        true
    }));
    let output = work();
    done.store(true, Ordering::Relaxed);
    if watcher.is_some_and(|w| w.join().unwrap_or(false)) && LOWERED.fetch_sub(1, Ordering::SeqCst) == 1 { crate::set_above(app, true); }
    output
}
