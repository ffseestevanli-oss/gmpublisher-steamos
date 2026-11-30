use std::{
	fs,
	os::fd::RawFd,
	path::PathBuf,
	sync::{
		atomic::{AtomicBool, Ordering},
		Mutex, OnceLock,
	},
	thread,
	time::{Duration, Instant},
};

use steamworks::{AppId, Client};

use crate::log::log;

pub const GMOD_APP_ID: AppId = AppId(4000);

static CLIENT: OnceLock<Client> = OnceLock::new();

/// Set when the app is closing, so the Steam thread stops and tells Steam we're done.
static CLOSING: AtomicBool = AtomicBool::new(false);
/// Whether Steam has been told we're done, so it's only told once.
static RELEASED: AtomicBool = AtomicBool::new(false);
static THREAD: Mutex<Option<thread::JoinHandle<()>>> = Mutex::new(None);

/// The Steam client, once connected. Its callbacks are pumped by the thread `connect` starts, so
/// other threads can make calls and wait for the results.
pub fn client() -> Option<Client> {
	CLIENT.get().cloned()
}

#[derive(Debug)]
pub struct SteamInfo {
	pub persona: String,
	pub steam_id: u64,
	pub gmod_dir: Option<PathBuf>,
	pub subscribed_items: usize,
}

/// Connects to the running Steam client on a background thread, retrying until Steam is up,
/// then keeps pumping Steam callbacks for the lifetime of the app. `on_avatar` gets the signed-in
/// user's avatar as an image file once Steam has it.
pub fn connect(
	on_waiting: impl Fn() + Send + 'static,
	on_connected: impl FnOnce(SteamInfo) + Send + 'static,
	on_avatar: impl FnOnce(PathBuf) + Send + 'static,
) {
	let handle = thread::spawn(move || {
		let (client, single) = loop {
			if closing() {
				return;
			}
			match Client::init_app(GMOD_APP_ID) {
				Ok(connection) => break connection,
				Err(_) => {
					on_waiting();
					for _ in 0..20 {
						if closing() {
							return;
						}
						thread::sleep(Duration::from_millis(100));
					}
				}
			}
		};

		let _ = CLIENT.set(client.clone());
		keep_connection_from_children();
		let gmod_dir = PathBuf::from(client.apps().app_install_dir(GMOD_APP_ID));
		on_connected(SteamInfo {
			persona: client.friends().name(),
			steam_id: client.user().steam_id().raw(),
			gmod_dir: gmod_dir.is_dir().then_some(gmod_dir),
			subscribed_items: client.ugc().subscribed_items().len(),
		});

		// Steam may still be downloading the avatar, so keep asking for a while
		let me = client.friends().get_friend(client.user().steam_id());
		let mut on_avatar = Some(on_avatar);
		for tick in 0u32.. {
			if closing() {
				break;
			}
			single.run_callbacks();
			if tick % 40 == 0 {
				keep_connection_from_children();
			}
			if tick % 20 == 0 && tick <= 20 * 30 {
				if let Some(rgba) = me.large_avatar() {
					if let (Some(path), Some(on_avatar)) = (save_avatar(&rgba, 184), on_avatar.take()) {
						on_avatar(path);
					}
				}
			}
			thread::sleep(Duration::from_millis(50));
		}

		// Nothing else is pumping callbacks now, so this is the safe place to let go of Steam
		release();
	});
	*THREAD.lock().unwrap() = Some(handle);
}

extern "C" {
	/// From libsteam_api, which the steamworks crate links. The crate only calls this when its last
	/// `Client` is dropped, which never happens here: one is kept for the life of the app.
	fn SteamAPI_Shutdown();
}

fn closing() -> bool {
	CLOSING.load(Ordering::SeqCst)
}

/// Tells Steam that this app is done with Garry's Mod. Steam only shows Garry's Mod as running
/// for as long as it thinks we're still connected, and it can't always tell that we've gone by
/// itself: a program we opened (a browser, a file manager) can still hold our connection, and
/// inside a sandbox Steam can't see our process end. Saying so is the only reliable way.
fn release() {
	if CLIENT.get().is_some() && !RELEASED.swap(true, Ordering::SeqCst) {
		unsafe { SteamAPI_Shutdown() };
	}
}

/// Disconnects from Steam as the app closes. Call it once the window is gone, right before the
/// process exits; nothing may use Steam afterwards.
pub fn shutdown() {
	CLOSING.store(true, Ordering::SeqCst);

	// Steam is given a moment to answer, but a stuck Steam must never keep a closed app alive
	thread::spawn(|| {
		thread::sleep(Duration::from_secs(8));
		unsafe { libc::_exit(0) };
	});

	// The Steam thread lets go by itself when it sees we're closing
	if let Some(handle) = THREAD.lock().unwrap().take() {
		let deadline = Instant::now() + Duration::from_secs(3);
		while !handle.is_finished() && Instant::now() < deadline {
			thread::sleep(Duration::from_millis(10));
		}
	}
	// ...unless it's stuck inside a Steam call, in which case do it from here
	release();
}

/// Marks every file this process has open as not to be handed to the programs it starts. The
/// connection to Steam is one of those files, and a browser or file manager opened from the app
/// would otherwise keep it open, and Garry's Mod "running", for as long as it stays open itself.
fn keep_connection_from_children() {
	let Ok(open) = fs::read_dir("/proc/self/fd") else { return };
	let fds: Vec<RawFd> = open.flatten().filter_map(|entry| entry.file_name().to_str()?.parse().ok()).collect();
	for fd in fds.into_iter().filter(|fd| *fd > 2) {
		unsafe {
			let flags = libc::fcntl(fd, libc::F_GETFD);
			if flags != -1 && flags & libc::FD_CLOEXEC == 0 {
				libc::fcntl(fd, libc::F_SETFD, flags | libc::FD_CLOEXEC);
			}
		}
	}
}

/// Saves a square RGBA image from Steam as a BMP, which Qt reads without any extra plugins.
fn save_avatar(rgba: &[u8], size: usize) -> Option<PathBuf> {
	if rgba.len() != size * size * 4 {
		return None;
	}
	let row = size * 3 + (4 - size * 3 % 4) % 4;
	let pixels = row * size;
	let mut bmp = Vec::with_capacity(54 + pixels);
	bmp.extend_from_slice(b"BM");
	bmp.extend_from_slice(&((54 + pixels) as u32).to_le_bytes());
	bmp.extend_from_slice(&[0; 4]);
	bmp.extend_from_slice(&54u32.to_le_bytes());
	bmp.extend_from_slice(&40u32.to_le_bytes());
	bmp.extend_from_slice(&(size as i32).to_le_bytes());
	bmp.extend_from_slice(&(size as i32).to_le_bytes());
	bmp.extend_from_slice(&1u16.to_le_bytes());
	bmp.extend_from_slice(&24u16.to_le_bytes());
	bmp.extend_from_slice(&[0; 24]);
	// Rows go bottom to top, pixels as BGR
	for y in (0..size).rev() {
		let start = bmp.len();
		for pixel in rgba[y * size * 4..(y + 1) * size * 4].chunks_exact(4) {
			bmp.extend_from_slice(&[pixel[2], pixel[1], pixel[0]]);
		}
		bmp.resize(start + row, 0);
	}

	let path = dirs::cache_dir()?.join("gmpublisher").join("avatar.bmp");
	fs::create_dir_all(path.parent()?).ok()?;
	fs::write(&path, bmp).ok()?;
	Some(path)
}

/// How the running Steam client was installed. A sandboxed Steam can only read some folders.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Sandbox {
	None,
	Flatpak,
	Snap,
}

pub fn sandbox() -> Sandbox {
	let Ok(procs) = fs::read_dir("/proc") else { return Sandbox::None };
	for proc in procs.flatten() {
		let dir = proc.path();
		if fs::read_to_string(dir.join("comm")).map(|c| c.trim() != "steam").unwrap_or(true) {
			continue;
		}
		let cgroup = fs::read_to_string(dir.join("cgroup")).unwrap_or_default();
		if cgroup.contains("com.valvesoftware.Steam") || dir.join("root/.flatpak-info").exists() {
			return Sandbox::Flatpak;
		}
		if cgroup.contains("snap.steam") {
			return Sandbox::Snap;
		}
	}
	Sandbox::None
}

/// A folder for files Steam has to read, such as uploads, that the running Steam client can see
/// at the same path as gmpublisher.
pub fn shared_dir() -> PathBuf {
	let home = dirs::home_dir().unwrap_or_else(std::env::temp_dir);
	match sandbox() {
		Sandbox::Flatpak => home.join(".var/app/com.valvesoftware.Steam/cache/gmpublisher"),
		Sandbox::Snap => home.join("snap/steam/common/.cache/gmpublisher"),
		Sandbox::None => dirs::cache_dir().unwrap_or_else(std::env::temp_dir).join("gmpublisher"),
	}
}

extern "C" {
	/// In cpp/app.cpp, next to the `getpid` it provides: the process ID Steam's client library is
	/// given when it asks for this app's, or 0 for the real one.
	fn gmpublisher_set_steam_pid(pid: libc::pid_t);
}

/// Inside a Flatpak sandbox, gives Steam a process ID for this app that means something to a
/// Steam running outside it. Call it before connecting to Steam.
///
/// A sandbox numbers its processes from 1 again, so the app's own ID is a small number that, to
/// Steam, is some unrelated system process that never ends: Steam then shows Garry's Mod as
/// running until Steam itself is restarted, whatever the app says as it closes. The sandbox as a
/// whole does have a real process outside, which ends when the app does, so Steam is given that.
/// Only Steam's library is: the rest of the app needs its real process ID to work.
///
/// `GMPUBLISHER_STEAM_PID` overrides the process ID Steam is given, to diagnose problems.
pub fn use_host_pid() {
	if let Some(pid) = std::env::var("GMPUBLISHER_STEAM_PID").ok().and_then(|pid| pid.parse().ok()) {
		unsafe { gmpublisher_set_steam_pid(pid) };
		log(&format!("Steam will be told this app is process {pid} (from GMPUBLISHER_STEAM_PID)"));
		return;
	}
	if !std::path::Path::new("/.flatpak-info").exists() {
		return;
	}
	let cgroup = fs::read_to_string("/proc/self/cgroup").unwrap_or_default();
	match flatpak_host_pid(&cgroup) {
		Some(pid) => {
			unsafe { gmpublisher_set_steam_pid(pid) };
			log(&format!("Running in a Flatpak sandbox; Steam will be told this app is process {pid}"));
		}
		None => log(&format!(
			"Running in a Flatpak sandbox, but its process outside the sandbox wasn't found in {:?}. Steam may go on showing Garry's Mod as running after the app closes.",
			cgroup.trim()
		)),
	}
}

/// The process outside the sandbox that Flatpak started it with, from the sandbox's control
/// group: Flatpak puts every app it starts in one named `app-flatpak-<app ID>-<process ID>.scope`.
fn flatpak_host_pid(cgroup: &str) -> Option<libc::pid_t> {
	cgroup
		.split(['/', '\n'])
		.filter_map(|part| part.strip_prefix("app-flatpak-")?.strip_suffix(".scope"))
		.filter_map(|scope| scope.rsplit_once('-')?.1.parse().ok())
		.find(|pid| *pid > 1)
}

#[cfg(test)]
mod tests {
	use super::flatpak_host_pid;

	#[test]
	fn finds_the_flatpak_process_outside_the_sandbox() {
		let cgroup = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-flatpak-io.github.ffseestevanli_oss.gmpublisher-48213.scope\n";
		assert_eq!(flatpak_host_pid(cgroup), Some(48213));
		// cgroup v1 lists one line per controller
		let v1 = "12:pids:/user.slice\n1:name=systemd:/user.slice/user-1000.slice/user@1000.service/app-flatpak-org.example.App-771.scope\n";
		assert_eq!(flatpak_host_pid(v1), Some(771));
	}

	#[test]
	fn other_control_groups_have_no_flatpak_process() {
		assert_eq!(flatpak_host_pid("0::/user.slice/user-1000.slice/session-2.scope\n"), None);
		assert_eq!(flatpak_host_pid("0::/app.slice/app-org.kde.konsole-3f2a.scope\n"), None);
		assert_eq!(flatpak_host_pid("0::/\n"), None);
	}
}
