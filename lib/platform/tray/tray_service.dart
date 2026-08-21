import 'dart:io';

import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart' as tm;

import 'tray_presentation.dart';

/// What the user picked from the tray menu.
typedef TrayActionHandler = void Function(TrayAction action, String? taskId);

/// The tray icon, per OS.
///
/// Android has no tray at all (a foreground-service notification takes its
/// place in v2), which is the reason this is an interface with a no-op
/// fallback rather than a direct `tray_manager` call at the call site.
abstract class TrayService {
  Future<void> attach(TrayActionHandler onAction);

  Future<void> render(TrayPresentation presentation);

  Future<void> dispose();
}

class NoTrayService implements TrayService {
  const NoTrayService();

  @override
  Future<void> attach(TrayActionHandler onAction) async {}

  @override
  Future<void> render(TrayPresentation presentation) async {}

  @override
  Future<void> dispose() async {}
}

/// The Linux tray, via `tray_manager` and whatever StatusNotifierItem host the
/// desktop provides.
///
/// Two facts shape this class, both established by the M0 spike:
///
/// * `tray_manager`'s Linux plugin implements only setIcon, setTitle and
///   setContextMenu. `setToolTip` and `popUpContextMenu` throw
///   `MissingPluginException`, and no click callback ever fires — so the menu
///   is the whole interaction surface and the status text goes in it.
/// * GNOME ships no SNI host. Without the AppIndicator extension enabled,
///   every call below succeeds and no icon appears, which is why failures are
///   reported rather than swallowed.
class LinuxTrayService with tm.TrayListener implements TrayService {
  LinuxTrayService();

  TrayActionHandler? _onAction;
  final _keyedActions = <String, TrayMenuItem>{};
  String? _renderedIcon;

  @override
  Future<void> attach(TrayActionHandler onAction) async {
    _onAction = onAction;
    tm.trayManager.addListener(this);
  }

  @override
  Future<void> render(TrayPresentation presentation) async {
    // setIcon costs a file read and a D-Bus round trip, and render() is called
    // on every one-second tick. Only three icons exist, so skip the call when
    // nothing changed.
    if (presentation.iconPath != _renderedIcon) {
      await _guard('setIcon', () => tm.trayManager.setIcon(presentation.iconPath));
      _renderedIcon = presentation.iconPath;
    }

    await _guard('setTitle', () => tm.trayManager.setTitle(presentation.title));

    _keyedActions.clear();
    final items = <tm.MenuItem>[];
    for (final (index, item) in presentation.items.indexed) {
      if (item.isSeparator) {
        items.add(tm.MenuItem.separator());
        continue;
      }
      final key = 'item$index';
      _keyedActions[key] = item;
      items.add(tm.MenuItem(
        key: key,
        label: item.label,
        disabled: !item.enabled,
      ));
    }

    await _guard(
      'setContextMenu',
      () => tm.trayManager.setContextMenu(tm.Menu(items: items)),
    );
  }

  @override
  void onTrayMenuItemClick(tm.MenuItem menuItem) {
    final item = _keyedActions[menuItem.key];
    if (item == null || item.action == TrayAction.none) return;
    _onAction?.call(item.action, item.taskId);
  }

  @override
  Future<void> dispose() async {
    tm.trayManager.removeListener(this);
    await _guard('destroy', tm.trayManager.destroy);
  }

  Future<void> _guard(String call, Future<void> Function() body) async {
    try {
      await body();
    } on MissingPluginException {
      // A method this platform does not implement. Known and survivable; the
      // rest of the tray still works.
      stderr.writeln('tray: $call is not implemented on this platform');
    } catch (e) {
      stderr.writeln('tray: $call failed: $e');
    }
  }
}

/// The tray for this platform, or a no-op where there is none.
TrayService createTrayService() =>
    Platform.isLinux ? LinuxTrayService() : const NoTrayService();
