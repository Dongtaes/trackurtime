// M0 spike. Not part of the app.
//
// docs/design.md flags tray_manager and hotkey_manager as the two dependencies
// whose Linux behaviour must be proven before M3 is built on top of them. This
// entrypoint exercises both and prints what actually happened, so the answer is
// an observation rather than an assumption.
//
//   flutter run -d linux -t lib/spike_m0.dart
//
// Delete once M3 lands.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// Registered on the session bus by the appindicator/SNI host, if one exists.
/// Absent means no tray will appear no matter what tray_manager reports.
Future<bool> _sniHostPresent() async {
  try {
    final result = await Process.run('gdbus', [
      'call',
      '--session',
      '--dest',
      'org.freedesktop.DBus',
      '--object-path',
      '/org/freedesktop/DBus',
      '--method',
      'org.freedesktop.DBus.ListNames',
    ]);
    return result.stdout.toString().contains('StatusNotifierWatcher');
  } on ProcessException {
    return false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final session = Platform.environment['XDG_SESSION_TYPE'] ?? 'unknown';
  final desktop = Platform.environment['XDG_CURRENT_DESKTOP'] ?? 'unknown';
  stdout.writeln('SPIKE session=$session desktop=$desktop');
  stdout.writeln('SPIKE StatusNotifierWatcher: ${await _sniHostPresent()}');

  await windowManager.ensureInitialized();
  await hotKeyManager.unregisterAll();

  await windowManager.waitUntilReadyToShow(
    const WindowOptions(size: Size(560, 420), title: 'TrackUrTime M0 spike'),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );

  runApp(const _SpikeApp());
}

class _SpikeApp extends StatelessWidget {
  const _SpikeApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'M0 spike',
        theme: ThemeData.dark(useMaterial3: true),
        home: const _SpikeHome(),
      );
}

class _SpikeHome extends StatefulWidget {
  const _SpikeHome();

  @override
  State<_SpikeHome> createState() => _SpikeHomeState();
}

class _SpikeHomeState extends State<_SpikeHome> with TrayListener {
  final _log = <String>[];
  String _trayStatus = 'not attempted';
  String _hotkeyStatus = 'not attempted';

  @override
  void initState() {
    super.initState();
    trayManager.addListener(this);
    _setUpTray();
    _setUpHotkey();
  }

  @override
  void dispose() {
    trayManager.removeListener(this);
    hotKeyManager.unregisterAll();
    super.dispose();
  }

  void _note(String line) {
    stdout.writeln('SPIKE $line');
    if (mounted) setState(() => _log.insert(0, line));
  }

  Future<void> _setUpTray() async {
    // Each call is probed separately. tray_manager's Linux plugin implements
    // only a subset of the cross-platform API and throws MissingPluginException
    // for the rest, so one unimplemented method must not abort the ones that do
    // work -- which is exactly what a single try block did on the first run.
    await _probe('setIcon', () => trayManager.setIcon('assets/icons/tray_idle.png'));

    // The design asks for a tooltip ("Math - 00:42:13"). setToolTip does not
    // exist on Linux; setTitle is the AppIndicator label beside the icon and is
    // the closest thing available.
    await _probe('setToolTip', () => trayManager.setToolTip('TrackUrTime idle'));
    await _probe('setTitle', () => trayManager.setTitle('TrackUrTime idle'));

    await _probe(
      'setContextMenu',
      () => trayManager.setContextMenu(
        Menu(items: [
          // Where the running task and elapsed time have to live, since there
          // is no tooltip and no left-click event on Linux.
          MenuItem(key: 'status', label: 'Idle', disabled: true),
          MenuItem.separator(),
          MenuItem(key: 'toggle', label: 'Pause / Resume'),
          MenuItem(key: 'stop', label: 'Stop'),
          MenuItem.separator(),
          MenuItem(key: 'show', label: 'Show window'),
          MenuItem(key: 'quit', label: 'Quit'),
        ]),
      ),
    );

    setState(() => _trayStatus = _probeResults.join('   '));
  }

  final _probeResults = <String>[];

  Future<void> _probe(String name, Future<void> Function() call) async {
    try {
      await call();
      _probeResults.add('$name: ok');
      _note('tray $name: ok');
    } on MissingPluginException {
      _probeResults.add('$name: UNIMPLEMENTED');
      _note('tray $name: UNIMPLEMENTED on Linux');
    } catch (e) {
      _probeResults.add('$name: failed');
      _note('tray $name FAILED: $e');
    }
  }

  Future<void> _setUpHotkey() async {
    // keybinder-3.0 underneath, which grabs via X11. Registration succeeding
    // says nothing about whether the key will ever fire on Wayland — only
    // pressing it does.
    final hotKey = HotKey(
      key: PhysicalKeyboardKey.keyT,
      modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
      scope: HotKeyScope.system,
    );
    try {
      await hotKeyManager.register(
        hotKey,
        keyDownHandler: (_) => _note('HOTKEY FIRED (ctrl+alt+T)'),
      );
      setState(() => _hotkeyStatus = 'registered — now press ctrl+alt+T');
      _note('hotkey registered: ctrl+alt+T');
    } catch (e) {
      setState(() => _hotkeyStatus = 'FAILED: $e');
      _note('hotkey FAILED: $e');
    }
  }

  @override
  void onTrayIconMouseDown() => _note('tray: left click');

  @override
  void onTrayIconRightMouseDown() {
    _note('tray: right click');
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    _note('tray menu: ${menuItem.key}');
    if (menuItem.key == 'quit') exit(0);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('M0 spike')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('tray: $_trayStatus'),
              Text('hotkey: $_hotkeyStatus'),
              const SizedBox(height: 12),
              const Text('Click the tray icon, open its menu, press ctrl+alt+T.'),
              const Divider(),
              Expanded(
                child: ListView.builder(
                  itemCount: _log.length,
                  itemBuilder: (_, i) => Text(_log[i]),
                ),
              ),
            ],
          ),
        ),
      );
}
