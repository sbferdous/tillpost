import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/services/desktop_entry.dart';

void main() {
  test('installed PC: logo + launcher written for the user, desktop shortcut gets the logo, taskbar match added', () async {
    final tmp = Directory.systemTemp.createTempSync('fw');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final bundle = Directory('${tmp.path}/client/bin')..createSync(recursive: true);
    File('${bundle.path}/data/flutter_assets/assets/logo/app-icon-256.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3, 4]);
    final home = Directory('${tmp.path}/home')..createSync();
    final shortcut = File('${home.path}/Desktop/tillpost-pos.desktop')
      ..createSync(recursive: true)
      ..writeAsStringSync('[Desktop Entry]\nName=Tillpost\nExec=/opt/tillpost/client/tillpost-launch\nIcon=/opt/tillpost/tillpost.png\n');

    await DesktopEntry.refresh(
      env: {'TILLPOST_CLIENT_ROOT': '${tmp.path}/client', 'HOME': home.path},
      executable: '${bundle.path}/tillpost',
    );

    final icon = '${home.path}/.local/share/icons/hicolor/256x256/apps/tillpost-pos.png';
    expect(File(icon).readAsBytesSync(), [1, 2, 3, 4]);
    final menu = File('${home.path}/.local/share/applications/tillpost-pos.desktop').readAsStringSync();
    expect(menu, contains('Icon=$icon'));
    expect(menu, contains('StartupWMClass=org.tillpost.pos'));
    expect(menu, contains('Exec=${tmp.path}/client/tillpost-launch'));
    final s = shortcut.readAsStringSync();
    expect(s, contains('Icon=$icon'));
    expect(s, contains('Exec=/opt/tillpost/client/tillpost-launch'), reason: 'only the icon changes');
    expect('StartupWMClass'.allMatches(s).length, 1);
  });

  test('a developer run (no TILLPOST_CLIENT_ROOT) touches nothing', () async {
    final tmp = Directory.systemTemp.createTempSync('fw');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await DesktopEntry.refresh(env: {'HOME': tmp.path});
    expect(tmp.listSync(), isEmpty);
  });
}
