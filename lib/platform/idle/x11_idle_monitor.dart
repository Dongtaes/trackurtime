import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'idle_monitor.dart';

// XScreenSaverInfo, as declared in <X11/extensions/scrnsaver.h>. The field
// order and widths must match the C struct exactly on LP64.
final class _XScreenSaverInfo extends Struct {
  @Uint64()
  external int window;
  @Int32()
  external int state;
  @Int32()
  external int kind;
  @Uint64()
  external int since;

  /// Milliseconds since the last input event. The only field we want.
  @Uint64()
  external int idle;
  @Uint64()
  external int eventMask;
}

typedef _XOpenDisplayNative = Pointer<Void> Function(Pointer<Utf8>);
typedef _XOpenDisplay = Pointer<Void> Function(Pointer<Utf8>);

typedef _XDefaultRootWindowNative = Uint64 Function(Pointer<Void>);
typedef _XDefaultRootWindow = int Function(Pointer<Void>);

typedef _XCloseDisplayNative = Int32 Function(Pointer<Void>);
typedef _XCloseDisplay = int Function(Pointer<Void>);

typedef _XssAllocInfoNative = Pointer<_XScreenSaverInfo> Function();
typedef _XssAllocInfo = Pointer<_XScreenSaverInfo> Function();

typedef _XssQueryInfoNative = Int32 Function(
    Pointer<Void>, Uint64, Pointer<_XScreenSaverInfo>);
typedef _XssQueryInfo = int Function(
    Pointer<Void>, int, Pointer<_XScreenSaverInfo>);

/// Idle time from the X11 MIT-SCREEN-SAVER extension.
///
/// This is the only reliable source on X11, and it is what every other Linux
/// time tracker uses. On Wayland there is no equivalent an unprivileged app can
/// call, so [create] returns null there and the caller falls back to
/// [NoIdleMonitor] rather than pretending.
class X11IdleMonitor implements IdleMonitor {
  X11IdleMonitor._(this._display, this._root, this._queryInfo, this._info,
      this._closeDisplay);

  final Pointer<Void> _display;
  final int _root;
  final _XssQueryInfo _queryInfo;
  final Pointer<_XScreenSaverInfo> _info;
  final _XCloseDisplay _closeDisplay;

  bool _disposed = false;

  /// Returns null when X11 or the screensaver extension is unavailable —
  /// Wayland, a headless session, or a distro without libXss installed.
  static X11IdleMonitor? create() {
    if (!Platform.isLinux) return null;

    try {
      final x11 = DynamicLibrary.open('libX11.so.6');
      final xss = DynamicLibrary.open('libXss.so.1');

      final openDisplay =
          x11.lookupFunction<_XOpenDisplayNative, _XOpenDisplay>(
              'XOpenDisplay');
      final defaultRootWindow =
          x11.lookupFunction<_XDefaultRootWindowNative, _XDefaultRootWindow>(
              'XDefaultRootWindow');
      final closeDisplay =
          x11.lookupFunction<_XCloseDisplayNative, _XCloseDisplay>(
              'XCloseDisplay');
      final allocInfo =
          xss.lookupFunction<_XssAllocInfoNative, _XssAllocInfo>(
              'XScreenSaverAllocInfo');
      final queryInfo =
          xss.lookupFunction<_XssQueryInfoNative, _XssQueryInfo>(
              'XScreenSaverQueryInfo');

      final display = openDisplay(nullptr);
      if (display == nullptr) return null;

      final info = allocInfo();
      if (info == nullptr) {
        closeDisplay(display);
        return null;
      }

      final monitor = X11IdleMonitor._(
        display,
        defaultRootWindow(display),
        queryInfo,
        info,
        closeDisplay,
      );

      // Prove the extension actually answers before claiming support.
      if (queryInfo(display, monitor._root, info) == 0) {
        monitor.dispose();
        return null;
      }

      return monitor;
    } on ArgumentError {
      return null; // Library missing.
    } catch (_) {
      return null;
    }
  }

  @override
  bool get isSupported => !_disposed;

  @override
  Future<Duration?> idleTime() async {
    if (_disposed) return null;
    if (_queryInfo(_display, _root, _info) == 0) return null;
    return Duration(milliseconds: _info.ref.idle);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    malloc.free(_info);
    _closeDisplay(_display);
  }
}

/// The best idle monitor this machine can provide.
IdleMonitor createIdleMonitor() =>
    X11IdleMonitor.create() ?? const NoIdleMonitor();
