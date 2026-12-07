import 'dart:io';

/// The PC's menu / taskbar / desktop icon comes from a launcher file the installer wrote once; app updates only
/// replace the program folder. So on every start the app refreshes, for its own user, the launcher and the logo
/// it ships with — the icon then follows each update. Same file name as the system launcher, so it replaces it
/// in menus instead of adding a second entry.
class DesktopEntry {
  static const appId = 'org.tillpost.pos'; // GTK application id: lets the taskbar match the window to the launcher
  static const fileName = 'tillpost-pos.desktop';

  static String build({required String exec, required String icon}) => '''[Desktop Entry]
Type=Application
Name=Tillpost
Comment=Tillpost retail counter
Exec=$exec
Icon=$icon
StartupWMClass=$appId
Terminal=false
Categories=Office;Finance;
''';

  /// Swaps only the Icon= (and adds StartupWMClass) in an existing launcher, e.g. the desktop shortcut.
  static String withIcon(String desktopFile, String icon) {
    final lines = desktopFile.split('\n').map((l) => l.startsWith('Icon=') ? 'Icon=$icon' : l).toList();
    if (!lines.any((l) => l.startsWith('StartupWMClass='))) {
      final i = lines.indexWhere((l) => l.startsWith('Icon='));
      lines.insert(i < 0 ? lines.length : i + 1, 'StartupWMClass=$appId');
    }
    return lines.join('\n');
  }

  /// Installed builds only (started by tillpost-launch); never touches a developer's machine.
  static Future<void> refresh({Map<String, String>? env, String? executable}) async {
    try {
      final e = env ?? Platform.environment;
      final clientRoot = e['TILLPOST_CLIENT_ROOT'];
      final home = e['HOME'];
      if (!Platform.isLinux || clientRoot == null || home == null) return;
      final bundle = File(executable ?? Platform.resolvedExecutable).parent.path;
      final src = File('$bundle/data/flutter_assets/assets/logo/app-icon-256.png');
      if (!await src.exists()) return;

      final icon = File('$home/.local/share/icons/hicolor/256x256/apps/tillpost-pos.png');
      if (!await icon.exists() || await icon.length() != await src.length()) {
        await icon.parent.create(recursive: true);
        await src.copy(icon.path);
      }
      final exec = '$clientRoot/tillpost-launch';
      final menu = File('$home/.local/share/applications/$fileName');
      final want = build(exec: exec, icon: icon.path);
      if (!await menu.exists() || await menu.readAsString() != want) {
        await menu.parent.create(recursive: true);
        await menu.writeAsString(want);
      }
      // Desktop shortcut: edit in place (keeps GNOME's "Allow launching" mark on the file).
      final shortcut = File('$home/Desktop/$fileName');
      if (await shortcut.exists()) {
        final old = await shortcut.readAsString();
        final updated = withIcon(old, icon.path);
        if (updated != old) await shortcut.writeAsString(updated);
      }
    } catch (_) {
      // Cosmetic only: never stop the POS from starting.
    }
  }
}
