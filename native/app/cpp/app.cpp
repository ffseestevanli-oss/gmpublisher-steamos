#include "cpp/app.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QIcon>
#include <QPalette>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <QUrl>

#include <atomic>
#include <csignal>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/syscall.h>
#include <unistd.h>

// The process ID that Steam's client library gets when it asks for this app's, see steam::use_host_pid.
static std::atomic<pid_t> steamPid{0};

extern "C" {

void gmpublisher_set_steam_pid(pid_t pid)
{
	steamPid.store(pid, std::memory_order_relaxed);
}

// The thread that connects to Steam and runs its callbacks
static thread_local bool steamThread = false;

void gmpublisher_steam_thread()
{
	steamThread = true;
}

// Takes the C library's place for every library in the process, because the executable's own functions are found
// first. Everyone gets the real process ID except Steam's libraries, which are recognised by the thread they are
// called on or, on any other thread, by who is calling.
pid_t getpid() noexcept
{
	const pid_t forSteam = steamPid.load(std::memory_order_relaxed);
	if (forSteam != 0) {
		if (steamThread) {
			return forSteam;
		}
		Dl_info caller;
		if (dladdr(__builtin_return_address(0), &caller) != 0 && caller.dli_fname != nullptr) {
			const char *slash = std::strrchr(caller.dli_fname, '/');
			const char *name = slash != nullptr ? slash + 1 : caller.dli_fname;
			if (std::strncmp(name, "steamclient", 11) == 0 || std::strncmp(name, "libsteam_api", 12) == 0) {
				return forSteam;
			}
		}
	}
	return static_cast<pid_t>(syscall(SYS_getpid));
}

}

// Being asked to stop (Ctrl+C, kill, logging out, the terminal closing) closes the app the same way as its
// window's close button, so it still tells Steam it's done. Otherwise Steam goes on showing Garry's Mod as running.
static int quitPipe[2] = {-1, -1};

static void onQuitSignal(int)
{
	// Only async-signal-safe calls are allowed here: wake the event loop and let it do the quitting
	const char byte = 1;
	[[maybe_unused]] const ssize_t written = write(quitPipe[1], &byte, 1);
}

static void quitOnSignals(QApplication &app)
{
	if (pipe2(quitPipe, O_CLOEXEC | O_NONBLOCK) != 0) {
		return;
	}
	auto *notifier = new QSocketNotifier(quitPipe[0], QSocketNotifier::Read, &app);
	QObject::connect(notifier, &QSocketNotifier::activated, &app, [notifier]() {
		notifier->setEnabled(false);
		QCoreApplication::quit();
	});

	struct sigaction action = {};
	action.sa_handler = onQuitSignal;
	sigemptyset(&action.sa_mask);
	// One polite request each; if the app is too stuck to quit, asking again stops it the usual way
	action.sa_flags = SA_RESTART | SA_RESETHAND;
	for (const int signal : {SIGINT, SIGTERM, SIGHUP}) {
		sigaction(signal, &action, nullptr);
	}
}

// The Steventechno Edition always wears its dark rainbow colours, whatever the desktop's colour scheme is.
// KDE's styles read colours through KColorScheme, which follows KDE_COLOR_SCHEME_PATH, and everything else
// reads the application palette, so both get the same colours. GMPUBLISHER_SYSTEM_COLORS=1 keeps the desktop's.
static void applyRainbowColors(QApplication &app)
{
	if (!qEnvironmentVariableIsEmpty("GMPUBLISHER_SYSTEM_COLORS")) {
		return;
	}

	// KColorScheme needs a real file, so copy the scheme out of the resources
	QFile scheme(QStringLiteral(":/qt/qml/io/github/gmpublisher/assets/SteventechnoRainbow.colors"));
	const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
	const QString path = dir + QStringLiteral("/SteventechnoRainbow.colors");
	if (scheme.open(QIODevice::ReadOnly) && QDir().mkpath(dir)) {
		QFile out(path);
		if (out.open(QIODevice::WriteOnly | QIODevice::Truncate) && out.write(scheme.readAll()) >= 0) {
			out.close();
			app.setProperty("KDE_COLOR_SCHEME_PATH", path);
		}
	}

	const QColor ground(15, 14, 23), sidebar(23, 21, 31), button(31, 28, 43), raised(42, 37, 64);
	const QColor text(244, 242, 255), muted(169, 164, 196), highlight(106, 92, 255);

	QPalette palette;
	palette.setColor(QPalette::Window, ground);
	palette.setColor(QPalette::WindowText, text);
	palette.setColor(QPalette::Base, ground);
	palette.setColor(QPalette::AlternateBase, sidebar);
	palette.setColor(QPalette::Text, text);
	palette.setColor(QPalette::PlaceholderText, muted);
	palette.setColor(QPalette::Button, button);
	palette.setColor(QPalette::ButtonText, text);
	palette.setColor(QPalette::BrightText, Qt::white);
	palette.setColor(QPalette::ToolTipBase, raised);
	palette.setColor(QPalette::ToolTipText, text);
	palette.setColor(QPalette::Highlight, highlight);
	palette.setColor(QPalette::HighlightedText, Qt::white);
	palette.setColor(QPalette::Link, QColor(32, 197, 255));
	palette.setColor(QPalette::LinkVisited, QColor(208, 123, 255));
	palette.setColor(QPalette::Light, raised);
	palette.setColor(QPalette::Midlight, button);
	palette.setColor(QPalette::Mid, QColor(58, 53, 80));
	palette.setColor(QPalette::Dark, QColor(7, 6, 11));
	palette.setColor(QPalette::Shadow, Qt::black);
	for (const auto role : {QPalette::WindowText, QPalette::Text, QPalette::ButtonText}) {
		palette.setColor(QPalette::Disabled, role, muted);
	}
	app.setPalette(palette);
}

std::int32_t run_app()
{
	// QApplication (not QGuiApplication) so the KDE desktop style can use the Plasma theme
	static int argc = 1;
	static char arg0[] = "gmpublisher-qt";
	static char *argv[] = {arg0, nullptr};

	QApplication app(argc, argv);
	QApplication::setApplicationName(QStringLiteral("gmpublisher-qt"));
	QApplication::setApplicationDisplayName(QStringLiteral("gmpublisher Steventechno Edition"));
	QApplication::setOrganizationDomain(QStringLiteral("io.github.ffseestevanli_oss"));
	QApplication::setDesktopFileName(QStringLiteral("io.github.ffseestevanli_oss.gmpublisher"));
	// The bundled icon, so the AppImage has one too and an older installed icon can't win
	QApplication::setWindowIcon(QIcon(QStringLiteral(":/qt/qml/io/github/gmpublisher/assets/brand/gmpublisher-icon.png")));

	// Look like a native KDE app unless the user picked another Qt Quick style
	if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE")) {
		QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));
	}
	applyRainbowColors(app);
	quitOnSignals(app);

	QQmlApplicationEngine engine;
	QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, []() { QCoreApplication::exit(1); }, Qt::QueuedConnection);
	engine.load(QUrl(QStringLiteral("qrc:/qt/qml/io/github/gmpublisher/qml/Main.qml")));

	return app.exec();
}
