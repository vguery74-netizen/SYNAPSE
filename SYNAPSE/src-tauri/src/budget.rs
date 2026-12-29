//! Les coups d'œil sur Budget et Bourse : interroge le module compilé avec le modèle de PRISM (budget/main.swift). Lecture seule.
use tauri::AppHandle;

pub(crate) fn answer(output: &[u8], key: &str) -> Result<serde_json::Value, String> {
    let mut value: serde_json::Value = serde_json::from_slice(output).map_err(|_| "Le module Budget n'a pas répondu.".to_string())?;
    if let Some(error) = value["error"].as_str() { return Err(error.into()); }
    match value[key].take() { serde_json::Value::Null => Err("Le module Budget n'a pas répondu.".into()), glance => Ok(glance) }
}

#[tauri::command(async)]
pub fn budget_glance(app: AppHandle) -> Result<serde_json::Value, String> { answer(&crate::module::ask(&app, "synapse-budget", &[], true)?, "glance") }

#[tauri::command(async)]
pub fn stock_glance(app: AppHandle) -> Result<serde_json::Value, String> { answer(&crate::module::ask(&app, "synapse-budget", &["--bourse"], true)?, "stocks") }

#[cfg(test)]
mod tests {
    use super::answer;
    #[test]
    fn answers() {
        assert_eq!(answer(br#"{"glance":{"amount":"1"}}"#, "glance").unwrap()["amount"], "1");
        assert_eq!(answer(br#"{"error":"non"}"#, "glance").unwrap_err(), "non");
        for bad in [&b"{}"[..], b"", b"x", br#"{"glance":{}}"#] { assert!(answer(bad, "stocks").is_err()); }
    }
}
