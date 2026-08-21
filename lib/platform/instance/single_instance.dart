import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Handles a command sent by a second launch, returning the reply to write
/// back. Whatever it returns reaches the caller's stdout.
typedef InstanceCommandHandler = Future<String> Function(String command);

/// A Unix domain socket that makes a second launch talk to the first one
/// instead of starting a rival timer.
///
/// It is also the hotkey transport. `hotkey_manager` cannot see keystrokes
/// under Wayland (see CLAUDE.md, "M0 spike results"), so a desktop keybinding
/// runs `trackurtime toggle`, which is a second launch that sends one line
/// here and exits. The socket had to exist for single-instance anyway.
///
/// The protocol is deliberately one line of text in, one line of text out: it
/// is only ever spoken between two copies of this binary, and a human can
/// exercise it with `socat` when something looks wrong.
class SingleInstance {
  SingleInstance._(this._server, this._socketPath);

  final ServerSocket _server;
  final String _socketPath;

  /// Becomes this process's socket, or null when another live instance already
  /// owns it — in which case the caller should [send] its command and exit.
  static Future<SingleInstance?> bind({
    required String socketPath,
    required InstanceCommandHandler onCommand,
  }) async {
    // Ask before assuming. A socket file that exists proves nothing: it
    // outlives a `kill -9`, and treating a stale file as a live instance would
    // make the app permanently unlaunchable after one crash.
    if (await _isLive(socketPath)) return null;

    final file = File(socketPath);
    if (file.existsSync()) await file.delete();

    final address =
        InternetAddress(socketPath, type: InternetAddressType.unix);
    final server = await ServerSocket.bind(address, 0);
    final instance = SingleInstance._(server, socketPath);
    instance._serve(onCommand);
    return instance;
  }

  /// Sends one command to a running instance, returning its reply, or null if
  /// nothing is listening.
  static Future<String?> send(String socketPath, String command) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress(socketPath, type: InternetAddressType.unix),
        0,
      );
      socket.write('$command\n');
      await socket.flush();
      final reply = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      return reply;
    } on SocketException {
      return null; // No instance, or a stale socket file.
    } on TimeoutException {
      return null;
    } on StateError {
      return null; // Closed before replying.
    } finally {
      await socket?.close();
    }
  }

  /// `$XDG_RUNTIME_DIR/trackurtime.sock`, per the XDG basedir spec.
  ///
  /// Falls back to the system temp dir, because XDG_RUNTIME_DIR is unset under
  /// some session managers and inside containers, and failing to start is a
  /// far worse outcome than a less tidy socket path.
  static String defaultSocketPath([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final runtimeDir = env['XDG_RUNTIME_DIR'];
    final dir = (runtimeDir != null && runtimeDir.isNotEmpty)
        ? runtimeDir
        : Directory.systemTemp.path;
    return '$dir/trackurtime.sock';
  }

  static Future<bool> _isLive(String socketPath) async {
    if (!File(socketPath).existsSync()) return false;
    try {
      final socket = await Socket.connect(
        InternetAddress(socketPath, type: InternetAddressType.unix),
        0,
        timeout: const Duration(seconds: 2),
      );
      await socket.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _serve(InstanceCommandHandler onCommand) {
    _server.listen((client) {
      utf8.decoder
          .bind(client)
          .transform(const LineSplitter())
          .listen((line) async {
        String reply;
        try {
          reply = await onCommand(line.trim());
        } catch (e) {
          // One bad command must not take down the socket: it is the only
          // working global-hotkey path on Wayland.
          reply = 'error: $e';
        }
        client.write('$reply\n');
        await client.flush();
        await client.close();
      }, onError: (_) => client.close());
    });
  }

  Future<void> close() async {
    await _server.close();
    final file = File(_socketPath);
    if (file.existsSync()) await file.delete();
  }
}
