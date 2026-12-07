/// App-wide state for QML: the Steam connection, installed addons and remembered addon folders.
#[cxx_qt::bridge]
pub mod qobject {
	unsafe extern "C++" {
		include!("cxx-qt-lib/qstring.h");
		type QString = cxx_qt_lib::QString;
	}

	// Expose properties to QML in camelCase (steamStatus, gmodDir, ...)
	#[auto_cxx_name]
	extern "RustQt" {
		#[qobject]
		#[qml_element]
		#[qproperty(QString, steam_status)]
		#[qproperty(QString, persona)]
		// The signed-in user's Steam name and avatar file, for the sidebar
		#[qproperty(QString, persona_name)]
		#[qproperty(QString, avatar_path)]
		#[qproperty(QString, gmod_dir)]
		// garrysmod/addons inside gmod_dir, where file pickers start. Empty when Garry's Mod wasn't found.
		#[qproperty(QString, addons_dir)]
		#[qproperty(i32, subscribed_items)]
		#[qproperty(bool, connected)]
		// JSON array of installed addons (see library::InstalledAddon)
		#[qproperty(QString, installed_json)]
		#[qproperty(bool, scanning)]
		// JSON array of remembered addon folder paths
		#[qproperty(QString, projects_json)]
		// A file to open as soon as the window is up, from the command line
		#[qproperty(QString, open_at_start)]
		#[qproperty(QString, open_folder_at_start)]
		// JSON array of the user's published Workshop items (see workshop::MyItem)
		#[qproperty(QString, my_items_json)]
		#[qproperty(bool, loading_my_items)]
		#[qproperty(QString, my_items_error)]
		// JSON array of unpublished new items saved from the editor (see settings::drafts)
		#[qproperty(QString, drafts_json)]
		// JSON array of addon folders and GMAs recently uploaded from the editor, newest first
		#[qproperty(QString, recent_json)]
		type Backend = super::BackendRust;

		#[qinvokable]
		fn start(self: Pin<&mut Backend>);

		#[qinvokable]
		fn rescan(self: Pin<&mut Backend>);

		#[qinvokable]
		fn add_project(self: Pin<&mut Backend>, folder: &QString);

		#[qinvokable]
		fn remove_project(self: Pin<&mut Backend>, folder: &QString);

		#[qinvokable]
		fn refresh_my_items(self: Pin<&mut Backend>);

		// Saves a draft (a JSON object with an `id`), replacing the one with the same id
		#[qinvokable]
		fn save_draft(self: Pin<&mut Backend>, draft: &QString);

		#[qinvokable]
		fn delete_draft(self: Pin<&mut Backend>, id: &QString);

		// JSON array of the folders and GMAs in addons_dir (see gmod::AddonsDirEntry), newest first
		#[qinvokable]
		fn addons_dir_entries(self: &Backend) -> QString;

		// Remembers an addon folder or GMA that was just uploaded, for the editor's "Recently used"
		#[qinvokable]
		fn add_recent(self: Pin<&mut Backend>, path: &QString);
	}

	impl cxx_qt::Threading for Backend {}
}

use core::pin::Pin;
use std::path::PathBuf;

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;

use crate::{gmod, library, settings, steam, workshop};

pub struct BackendRust {
	steam_status: QString,
	persona: QString,
	persona_name: QString,
	avatar_path: QString,
	gmod_dir: QString,
	addons_dir: QString,
	subscribed_items: i32,
	connected: bool,
	installed_json: QString,
	scanning: bool,
	projects_json: QString,
	open_at_start: QString,
	open_folder_at_start: QString,
	my_items_json: QString,
	loading_my_items: bool,
	my_items_error: QString,
	drafts_json: QString,
	recent_json: QString,
	started: bool,
}

impl Default for BackendRust {
	fn default() -> Self {
		let gmod_dir = gmod::locate();
		Self {
			steam_status: QString::from("Connecting to Steam…"),
			persona: QString::default(),
			persona_name: QString::default(),
			avatar_path: QString::default(),
			addons_dir: QString::from(addons_dir_of(gmod_dir.as_deref()).as_str()),
			gmod_dir: QString::from(gmod_dir.map(|p| p.display().to_string()).unwrap_or_default().as_str()),
			subscribed_items: -1,
			connected: false,
			installed_json: QString::from("[]"),
			scanning: false,
			projects_json: QString::from(json(&settings::projects()).as_str()),
			open_at_start: QString::from(crate::OPEN_AT_START.get().map(String::as_str).unwrap_or_default()),
			open_folder_at_start: QString::from(crate::OPEN_FOLDER_AT_START.get().map(String::as_str).unwrap_or_default()),
			my_items_json: QString::from("[]"),
			loading_my_items: false,
			my_items_error: QString::default(),
			drafts_json: QString::from(json(&settings::drafts()).as_str()),
			recent_json: QString::from(json(&settings::recent()).as_str()),
			started: false,
		}
	}
}

fn addons_dir_of(gmod_dir: Option<&std::path::Path>) -> String {
	gmod_dir.and_then(gmod::addons_dir).map(|p| p.display().to_string()).unwrap_or_default()
}

fn json<T: serde::Serialize + ?Sized>(value: &T) -> String {
	serde_json::to_string(value).unwrap_or_else(|_| "[]".into())
}

impl qobject::Backend {
	fn start(mut self: Pin<&mut Self>) {
		if self.as_ref().rust().started {
			return;
		}
		self.as_mut().rust_mut().started = true;
		self.as_mut().rescan();

		let waiting = self.qt_thread();
		let connected = self.qt_thread();
		let avatar = self.qt_thread();
		steam::connect(
			move || {
				let _ = waiting.queue(|backend| {
					backend.set_steam_status(QString::from("Waiting for Steam. Make sure Steam is running and you're signed in."));
				});
			},
			move |info| {
				let _ = connected.queue(move |mut backend| {
					backend.as_mut().set_steam_status(QString::from("Connected"));
					backend.as_mut().set_persona(QString::from(format!("{} ({})", info.persona, info.steam_id).as_str()));
					backend.as_mut().set_persona_name(QString::from(info.persona.as_str()));
					backend.as_mut().set_subscribed_items(info.subscribed_items as i32);
					let found_gmod = backend.gmod_dir().is_empty() && info.gmod_dir.is_some();
					if let Some(dir) = info.gmod_dir {
						backend.as_mut().set_addons_dir(QString::from(addons_dir_of(Some(&dir)).as_str()));
						backend.as_mut().set_gmod_dir(QString::from(dir.display().to_string().as_str()));
					}
					backend.as_mut().set_connected(true);
					if found_gmod {
						backend.rescan();
					}
				});
			},
			move |path| {
				let _ = avatar.queue(move |backend| {
					backend.set_avatar_path(QString::from(path.display().to_string().as_str()));
				});
			},
		);
	}

	fn rescan(mut self: Pin<&mut Self>) {
		if *self.scanning() {
			return;
		}
		self.as_mut().set_scanning(true);
		let gmod_dir = Some(PathBuf::from(self.gmod_dir().to_string())).filter(|p| !p.as_os_str().is_empty());
		let thread = self.qt_thread();
		std::thread::spawn(move || {
			let installed = json(&library::scan(gmod_dir.as_ref()));
			let _ = thread.queue(move |mut backend| {
				backend.as_mut().set_installed_json(QString::from(installed.as_str()));
				backend.set_scanning(false);
			});
		});
	}

	fn add_project(self: Pin<&mut Self>, folder: &QString) {
		let mut projects = settings::projects();
		let folder = folder.to_string();
		if !folder.is_empty() && !projects.contains(&folder) {
			projects.push(folder);
		}
		self.save_projects(projects);
	}

	fn remove_project(self: Pin<&mut Self>, folder: &QString) {
		let folder = folder.to_string();
		let projects = settings::projects().into_iter().filter(|p| *p != folder).collect();
		self.save_projects(projects);
	}

	fn refresh_my_items(mut self: Pin<&mut Self>) {
		if *self.loading_my_items() {
			return;
		}
		self.as_mut().set_my_items_error(QString::default());
		self.as_mut().set_loading_my_items(true);
		let thread = self.qt_thread();
		std::thread::spawn(move || {
			let result = workshop::my_items();
			let _ = thread.queue(move |mut backend| {
				backend.as_mut().set_loading_my_items(false);
				match result {
					Ok(items) => backend.set_my_items_json(QString::from(json(&items).as_str())),
					Err(err) => backend.set_my_items_error(QString::from(err.as_str())),
				}
			});
		});
	}

	fn save_draft(self: Pin<&mut Self>, draft: &QString) {
		let Ok(draft) = serde_json::from_str::<serde_json::Value>(&draft.to_string()) else { return };
		let Some(id) = draft.get("id").and_then(|id| id.as_str()).filter(|id| !id.is_empty()).map(str::to_owned) else { return };
		// The latest save goes to the front
		let mut drafts: Vec<_> = settings::drafts().into_iter().filter(|d| d.get("id").and_then(|i| i.as_str()) != Some(id.as_str())).collect();
		drafts.insert(0, draft);
		self.save_drafts(drafts);
	}

	fn delete_draft(self: Pin<&mut Self>, id: &QString) {
		let id = id.to_string();
		let drafts = settings::drafts().into_iter().filter(|d| d.get("id").and_then(|i| i.as_str()) != Some(id.as_str())).collect();
		self.save_drafts(drafts);
	}

	fn addons_dir_entries(&self) -> QString {
		let dir = self.addons_dir().to_string();
		if dir.is_empty() {
			return QString::from("[]");
		}
		QString::from(json(&gmod::addons_dir_entries(std::path::Path::new(&dir))).as_str())
	}

	fn add_recent(self: Pin<&mut Self>, path: &QString) {
		let path = path.to_string();
		if path.is_empty() {
			return;
		}
		let recent = settings::add_recent(&path);
		self.set_recent_json(QString::from(json(&recent).as_str()));
	}

	fn save_drafts(self: Pin<&mut Self>, drafts: Vec<serde_json::Value>) {
		settings::set_drafts(&drafts);
		self.set_drafts_json(QString::from(json(&drafts).as_str()));
	}

	fn save_projects(self: Pin<&mut Self>, projects: Vec<String>) {
		settings::set_projects(&projects);
		self.set_projects_json(QString::from(json(&projects).as_str()));
	}
}
