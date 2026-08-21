import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/platform/autostart/autostart_service.dart';

void main() {
  late Directory dir;
  late XdgAutostart autostart;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('trackurtime_autostart');
    autostart = XdgAutostart(
      autostartDir: dir.path,
      executablePath: '/opt/trackurtime/trackurtime',
    );
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('is off until asked for', () async {
    expect(await autostart.isEnabled(), isFalse);
  });

  test('enabling writes a desktop entry that survives a re-read', () async {
    await autostart.enable();

    expect(await autostart.isEnabled(), isTrue);
    expect(File('${dir.path}/trackurtime.desktop').existsSync(), isTrue);
  });

  test('the entry launches minimised', () async {
    await autostart.enable();
    final contents =
        await File('${dir.path}/trackurtime.desktop').readAsString();

    expect(
      contents,
      contains('Exec=/opt/trackurtime/trackurtime --minimized'),
      reason: 'an autostarted tracker that steals focus at every login is a '
          'tracker the user turns off',
    );
  });

  test('the entry is a valid desktop file', () async {
    await autostart.enable();
    final lines =
        await File('${dir.path}/trackurtime.desktop').readAsLines();

    expect(lines.first, '[Desktop Entry]');
    expect(lines, contains('Type=Application'));
    expect(lines, contains('Name=TrackUrTime'));
    expect(lines, contains('X-GNOME-Autostart-enabled=true'));
  });

  test('enabling twice does not append to the file', () async {
    await autostart.enable();
    await autostart.enable();

    final contents =
        await File('${dir.path}/trackurtime.desktop').readAsString();

    expect('[Desktop Entry]'.allMatches(contents).length, 1);
  });

  test('disabling removes the entry', () async {
    await autostart.enable();
    await autostart.disable();

    expect(await autostart.isEnabled(), isFalse);
    expect(File('${dir.path}/trackurtime.desktop').existsSync(), isFalse);
  });

  test('disabling when it was never enabled is not an error', () async {
    await autostart.disable();

    expect(await autostart.isEnabled(), isFalse);
  });

  test('a missing autostart directory is created rather than fatal', () async {
    final nested = XdgAutostart(
      autostartDir: '${dir.path}/config/autostart',
      executablePath: '/opt/trackurtime/trackurtime',
    );

    await nested.enable();

    expect(await nested.isEnabled(), isTrue,
        reason: '~/.config/autostart does not exist on a fresh account');
  });

  test('a path with spaces is quoted so the entry still parses', () async {
    final spaced = XdgAutostart(
      autostartDir: dir.path,
      executablePath: '/home/me/My Apps/trackurtime',
    );

    await spaced.enable();
    final contents =
        await File('${dir.path}/trackurtime.desktop').readAsString();

    expect(contents, contains('Exec="/home/me/My Apps/trackurtime" --minimized'));
  });

  test('the default location is the XDG config dir', () {
    expect(
      XdgAutostart.defaultAutostartDir({'XDG_CONFIG_HOME': '/home/me/.config'}),
      '/home/me/.config/autostart',
    );
  });

  test('an unset XDG_CONFIG_HOME falls back to ~/.config', () {
    expect(
      XdgAutostart.defaultAutostartDir({'HOME': '/home/me'}),
      '/home/me/.config/autostart',
    );
  });
}
