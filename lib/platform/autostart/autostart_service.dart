import 'dart:io';

/// Whether the app starts itself at login.
abstract class AutostartService {
  Future<bool> isEnabled();

  Future<void> enable();

  Future<void> disable();
}

class NoAutostartService implements AutostartService {
  const NoAutostartService();

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<void> enable() async {}

  @override
  Future<void> disable() async {}
}

/// Autostart via an XDG desktop entry in `~/.config/autostart`.
///
/// Written directly rather than through `launch_at_startup`, because the file
/// is nine lines of text and doing it here makes it testable against a temp
/// directory — where the package would need a real installed application to
/// describe.
class XdgAutostart implements AutostartService {
  XdgAutostart({required this.autostartDir, required this.executablePath});

  /// The running binary, which is what a login session should re-launch.
  factory XdgAutostart.forThisBinary() => XdgAutostart(
        autostartDir: defaultAutostartDir(),
        executablePath: Platform.resolvedExecutable,
      );

  final String autostartDir;
  final String executablePath;

  static const _fileName = 'trackurtime.desktop';

  /// `$XDG_CONFIG_HOME/autostart`, per the XDG basedir spec, falling back to
  /// `~/.config/autostart`.
  static String defaultAutostartDir([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final configHome = env['XDG_CONFIG_HOME'];
    if (configHome != null && configHome.isNotEmpty) {
      return '$configHome/autostart';
    }
    return '${env['HOME'] ?? ''}/.config/autostart';
  }

  File get _file => File('$autostartDir/$_fileName');

  @override
  Future<bool> isEnabled() async => _file.exists();

  @override
  Future<void> enable() async {
    await Directory(autostartDir).create(recursive: true);
    // Written whole rather than appended, so enabling twice cannot produce a
    // file with two [Desktop Entry] sections.
    await _file.writeAsString(_entry());
  }

  @override
  Future<void> disable() async {
    if (await _file.exists()) await _file.delete();
  }

  String _entry() {
    // --minimized so a login does not open a window the user did not ask for;
    // the tray is the point.
    final exec = executablePath.contains(' ')
        ? '"$executablePath" --minimized'
        : '$executablePath --minimized';

    return '''
[Desktop Entry]
Type=Application
Name=TrackUrTime
Comment=Personal time tracker
Exec=$exec
Terminal=false
X-GNOME-Autostart-enabled=true
''';
  }
}

AutostartService createAutostartService() =>
    Platform.isLinux ? XdgAutostart.forThisBinary() : const NoAutostartService();
