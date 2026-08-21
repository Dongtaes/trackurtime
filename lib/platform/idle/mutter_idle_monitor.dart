import 'package:dbus/dbus.dart';
import 'package:meta/meta.dart';

import 'idle_monitor.dart';

/// Where an idle time in milliseconds comes from.
///
/// Extracted so the monitor's parsing and failure handling can be tested
/// without a live session bus; [_MutterIdletimeSource] is the only real
/// implementation.
abstract class IdletimeSource {
  Future<int> idleMillis();

  Future<void> close();
}

class _MutterIdletimeSource implements IdletimeSource {
  _MutterIdletimeSource(this._client)
      : _object = DBusRemoteObject(
          _client,
          name: 'org.gnome.Mutter.IdleMonitor',
          path: DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'),
        );

  final DBusClient _client;
  final DBusRemoteObject _object;

  @override
  Future<int> idleMillis() async {
    final result = await _object.callMethod(
      'org.gnome.Mutter.IdleMonitor',
      'GetIdletime',
      [],
      replySignature: DBusSignature('t'),
    );
    return result.returnValues[0].asUint64();
  }

  @override
  Future<void> close() => _client.close();
}

/// Idle time from GNOME's Mutter, over the session bus.
///
/// This is the Wayland answer to `X11IdleMonitor`: a Wayland compositor never
/// exposes an equivalent of MIT-SCREEN-SAVER to unprivileged clients, but
/// Mutter is itself the compositor and will tell us what it knows. It works on
/// GNOME under X11 too, so it is a strictly better first choice than nothing —
/// but only on GNOME, which is why it is a third implementation rather than a
/// replacement.
class MutterIdleMonitor implements IdleMonitor {
  MutterIdleMonitor._(this._source);

  /// Test seam. Prefer [create], which proves the source answers first.
  @visibleForTesting
  factory MutterIdleMonitor.forTesting(IdletimeSource source) =>
      MutterIdleMonitor._(source);

  final IdletimeSource _source;
  bool _disposed = false;
  bool _failed = false;

  /// Returns null when there is no session bus, no Mutter, or Mutter refuses
  /// the call — anything that is not GNOME, in practice. [connect] exists for
  /// tests; production passes nothing.
  static Future<MutterIdleMonitor?> create({
    Future<IdletimeSource> Function()? connect,
  }) async {
    IdletimeSource? source;
    try {
      source = await (connect ?? _connectToSessionBus)();
      // Prove Mutter actually answers before claiming support. A monitor that
      // reports isSupported and then returns null forever would leave the UI
      // offering an idle setting that silently does nothing.
      await source.idleMillis();
      return MutterIdleMonitor._(source);
    } catch (_) {
      await source?.close().catchError((_) {});
      return null;
    }
  }

  static Future<IdletimeSource> _connectToSessionBus() async =>
      _MutterIdletimeSource(DBusClient.session());

  @override
  bool get isSupported => !_disposed && !_failed;

  @override
  Future<Duration?> idleTime() async {
    if (_disposed) return null;
    try {
      return Duration(milliseconds: await _source.idleMillis());
    } catch (_) {
      // The bus can go away with the session. Idle detection is a convenience;
      // losing it must never take the timer down with it.
      _failed = true;
      return null;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _source.close().catchError((_) {});
  }
}
