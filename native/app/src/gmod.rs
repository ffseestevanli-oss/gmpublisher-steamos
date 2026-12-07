use std::{
	fs,
	path::{Path, PathBuf},
};

/// Every place a Linux Steam install keeps its root, native first, then Flatpak and Snap.
fn steam_roots() -> Vec<PathBuf> {
	let Some(home) = dirs::home_dir() else { return Vec::new() };
	[
		".steam/steam",
		".steam/root",
		".local/share/Steam",
		".var/app/com.valvesoftware.Steam/.steam/steam",
		".var/app/com.valvesoftware.Steam/.local/share/Steam",
		".var/app/com.valvesoftware.Steam/data/Steam",
		"snap/steam/common/.steam/steam",
		"snap/steam/common/.local/share/Steam",
	]
	.into_iter()
	.map(|p| home.join(p))
	.filter(|p| p.is_dir())
	.collect()
}

/// Steam library folders from every Steam root, including SD cards and external drives.
pub fn steam_libraries() -> Vec<PathBuf> {
	let path_regex = regex::Regex::new(r#"(?m)^\s*"path"\s+"(.+?)"\s*$"#).unwrap();

	let mut libraries: Vec<PathBuf> = Vec::new();
	let mut add = |path: PathBuf| {
		let path = fs::canonicalize(&path).unwrap_or(path);
		if !libraries.contains(&path) {
			libraries.push(path);
		}
	};

	for root in steam_roots() {
		add(root.clone());
		if let Ok(vdf) = fs::read_to_string(root.join("steamapps/libraryfolders.vdf")) {
			for path in path_regex.captures_iter(&vdf) {
				add(PathBuf::from(path[1].replace("\\\\", "\\")));
			}
		}
	}

	libraries
}

/// The game's content folder inside the install: `garrysmod` on Linux, `GarrysMod` on older installs.
pub fn content_dir(gmod_dir: &Path) -> Option<PathBuf> {
	["garrysmod", "GarrysMod"].into_iter().map(|name| gmod_dir.join(name)).find(|dir| dir.join("addons").is_dir())
}

/// `garrysmod/addons` inside the install, where addon folders and loose GMAs live.
pub fn addons_dir(gmod_dir: &Path) -> Option<PathBuf> {
	content_dir(gmod_dir).map(|dir| dir.join("addons"))
}

/// A folder or GMA sitting in `garrysmod/addons`, for the editor's quick picker.
#[derive(serde::Serialize, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AddonsDirEntry {
	pub name: String,
	pub path: String,
	/// "folder" or "gma"
	pub kind: &'static str,
	/// The title from the folder's addon.json, when it has one.
	pub title: String,
	pub has_addon_json: bool,
	/// Seconds since the Unix epoch, so the most recently worked on come first.
	pub modified: u64,
}

/// What's in an addons folder, most recently changed first.
pub fn addons_dir_entries(addons_dir: &Path) -> Vec<AddonsDirEntry> {
	let Ok(read) = fs::read_dir(addons_dir) else { return Vec::new() };
	let mut entries: Vec<AddonsDirEntry> = read
		.filter_map(Result::ok)
		.filter_map(|entry| {
			let path = entry.path();
			let name = entry.file_name().to_string_lossy().into_owned();
			if name.starts_with('.') {
				return None;
			}
			let modified = entry
				.metadata()
				.and_then(|m| m.modified())
				.ok()
				.and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
				.map_or(0, |d| d.as_secs());
			let (kind, title, has_addon_json) = if path.is_dir() {
				let addon = gmpublisher_core::AddonJson::load(&path).ok().flatten();
				("folder", addon.as_ref().map(|a| a.title.trim().to_owned()).unwrap_or_default(), addon.is_some())
			} else if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("gma")) {
				("gma", String::new(), false)
			} else {
				return None;
			};
			Some(AddonsDirEntry { name, path: path.display().to_string(), kind, title, has_addon_json, modified })
		})
		.collect();
	entries.sort_by(|a, b| b.modified.cmp(&a.modified).then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())));
	entries
}

pub fn is_gmod_dir(path: &Path) -> bool {
	content_dir(path).is_some()
}

/// Folders where Steam keeps downloaded Workshop items for Garry's Mod, one subfolder per item.
pub fn workshop_dirs() -> Vec<PathBuf> {
	steam_libraries().into_iter().map(|library| library.join("steamapps/workshop/content/4000")).filter(|dir| dir.is_dir()).collect()
}

/// Finds Garry's Mod without needing Steam to be running.
pub fn locate() -> Option<PathBuf> {
	steam_libraries()
		.into_iter()
		.map(|library| library.join("steamapps/common/GarrysMod"))
		.find(|dir| is_gmod_dir(dir))
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn finds_gmod_in_secondary_library() {
		let home = std::env::temp_dir().join(format!("gmpublisher-test-{}", std::process::id()));
		let steam = home.join(".local/share/Steam");
		let sd = home.join("sd");
		fs::create_dir_all(steam.join("steamapps")).unwrap();
		fs::create_dir_all(sd.join("steamapps/common/GarrysMod/garrysmod/addons")).unwrap();
		// An empty Flatpak Steam directory must not hide the native install
		fs::create_dir_all(home.join(".var/app/com.valvesoftware.Steam/.steam/steam")).unwrap();
		fs::write(
			steam.join("steamapps/libraryfolders.vdf"),
			format!("\"libraryfolders\"\n{{\n\t\"0\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n\t\"1\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n}}\n", steam.display(), sd.display()),
		)
		.unwrap();

		// HOME is process-wide, so both tests that need it run in this one
		std::env::set_var("HOME", &home);
		assert_eq!(locate(), Some(fs::canonicalize(&sd).unwrap().join("steamapps/common/GarrysMod")));
		fs::remove_dir_all(&home).ok();
	}

	#[test]
	fn lists_addon_folders_and_gmas() {
		let dir = std::env::temp_dir().join(format!("gmpublisher-addons-test-{}", std::process::id()));
		fs::create_dir_all(dir.join("my_addon")).unwrap();
		fs::write(dir.join("my_addon/addon.json"), r#"{"title": "My Addon", "type": "tool", "tags": ["fun"]}"#).unwrap();
		fs::create_dir_all(dir.join("loose_folder")).unwrap();
		fs::create_dir_all(dir.join(".hidden")).unwrap();
		fs::write(dir.join("packed.gma"), b"GMAD").unwrap();
		fs::write(dir.join("notes.txt"), b"").unwrap();

		let mut entries = addons_dir_entries(&dir);
		entries.sort_by(|a, b| a.name.cmp(&b.name));
		let summary: Vec<_> = entries.iter().map(|e| (e.name.as_str(), e.kind, e.title.as_str(), e.has_addon_json)).collect();
		assert_eq!(summary, [("loose_folder", "folder", "", false), ("my_addon", "folder", "My Addon", true), ("packed.gma", "gma", "", false)]);
		fs::remove_dir_all(&dir).ok();
	}
}
