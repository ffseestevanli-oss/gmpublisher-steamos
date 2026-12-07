//! What gmpublisher remembers between runs, kept in `$XDG_CONFIG_HOME/gmpublisher`.

use std::{collections::HashMap, fs, path::PathBuf};

/// Remembered addon folders, in `projects.json`.
fn file() -> Option<PathBuf> {
	Some(dirs::config_dir()?.join("gmpublisher/projects.json"))
}

pub fn projects() -> Vec<String> {
	file().and_then(|f| fs::read_to_string(f).ok()).and_then(|text| serde_json::from_str(&text).ok()).unwrap_or_default()
}

pub fn set_projects(projects: &[String]) {
	let Some(file) = file() else { return };
	if let Some(dir) = file.parent() {
		let _ = fs::create_dir_all(dir);
	}
	if let Ok(json) = serde_json::to_string_pretty(projects) {
		let _ = fs::write(file, json);
	}
}

/// Which Workshop item each addon folder publishes to, in `workshop.json`.
fn workshop_file() -> Option<PathBuf> {
	Some(dirs::config_dir()?.join("gmpublisher/workshop.json"))
}

pub fn workshop_ids() -> HashMap<String, u64> {
	workshop_file().and_then(|f| fs::read_to_string(f).ok()).and_then(|text| serde_json::from_str(&text).ok()).unwrap_or_default()
}

pub fn workshop_id(folder: &str) -> Option<u64> {
	workshop_ids().get(folder).copied()
}

pub fn set_workshop_id(folder: &str, id: Option<u64>) {
	let Some(file) = workshop_file() else { return };
	let mut ids = workshop_ids();
	match id {
		Some(id) => ids.insert(folder.to_owned(), id),
		None => ids.remove(folder),
	};
	if let Some(dir) = file.parent() {
		let _ = fs::create_dir_all(dir);
	}
	if let Ok(json) = serde_json::to_string_pretty(&ids) {
		let _ = fs::write(file, json);
	}
}

/// Addon folders and GMAs most recently uploaded from the editor, in `recent.json`, newest first.
fn recent_file() -> Option<PathBuf> {
	Some(dirs::config_dir()?.join("gmpublisher/recent.json"))
}

const RECENT_LIMIT: usize = 12;

pub fn recent() -> Vec<String> {
	recent_file().and_then(|f| fs::read_to_string(f).ok()).and_then(|text| serde_json::from_str(&text).ok()).unwrap_or_default()
}

/// Puts `path` first in the recent list, and returns the new list.
pub fn add_recent(path: &str) -> Vec<String> {
	let mut recent: Vec<String> = recent().into_iter().filter(|p| p != path).collect();
	recent.insert(0, path.to_owned());
	recent.truncate(RECENT_LIMIT);
	if let Some(file) = recent_file() {
		if let Some(dir) = file.parent() {
			let _ = fs::create_dir_all(dir);
		}
		if let Ok(json) = serde_json::to_string_pretty(&recent) {
			let _ = fs::write(file, json);
		}
	}
	recent
}

/// New Workshop items that were cancelled before publishing, in `drafts.json`, newest first.
/// Each draft is the editor's fields as QML saved them, with an `id` to find it again.
fn drafts_file() -> Option<PathBuf> {
	Some(dirs::config_dir()?.join("gmpublisher/drafts.json"))
}

pub fn drafts() -> Vec<serde_json::Value> {
	drafts_file().and_then(|f| fs::read_to_string(f).ok()).and_then(|text| serde_json::from_str(&text).ok()).unwrap_or_default()
}

pub fn set_drafts(drafts: &[serde_json::Value]) {
	let Some(file) = drafts_file() else { return };
	if let Some(dir) = file.parent() {
		let _ = fs::create_dir_all(dir);
	}
	if let Ok(json) = serde_json::to_string_pretty(drafts) {
		let _ = fs::write(file, json);
	}
}
