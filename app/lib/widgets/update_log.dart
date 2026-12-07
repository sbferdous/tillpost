import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../services/update_service.dart';

/// "1.1.0 (build 5)" for release builds, "developer build" when run from source.
String get appVersionLabel => appBuild > 0 ? '$appVersion (build $appBuild)' : 'developer build';

/// assets/changelog.txt lines are `build|date|what changed`, newest first; scripts/release.sh prepends one per release.
List<(int, String, String)> parseChangelog(String text) => [
      for (final line in text.split('\n'))
        if (line.split('|') case [final b, final d, ...final rest] when int.tryParse(b.trim()) != null)
          (int.parse(b.trim()), d.trim(), rest.join('|').trim()),
    ];

/// App version + what changed in each build. Shown in PC Settings → System and the phone menu.
class UpdateLog extends StatelessWidget {
  const UpdateLog({super.key});

  static const _num = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: rootBundle.loadString('assets/changelog.txt'),
      builder: (context, snap) {
        final entries = parseChangelog(snap.data ?? '');
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('This app: $appVersionLabel',
              key: const ValueKey('app_version_label'),
              style: _num.copyWith(color: Zinc.text, fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          if (snap.connectionState == ConnectionState.done && entries.isEmpty)
            Text('No update notes yet.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          for (final (build, date, notes) in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 64,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  decoration: BoxDecoration(
                    color: build == appBuild ? Zinc.accent : Zinc.raised,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  alignment: Alignment.center,
                  child: Text('build $build', style: _num.copyWith(color: Zinc.text, fontSize: 11, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(notes, style: TextStyle(color: Zinc.text, fontSize: 13)),
                    Text(build == appBuild ? '$date · installed' : date, style: _num.copyWith(color: Zinc.muted, fontSize: 11)),
                  ]),
                ),
              ]),
            ),
        ]);
      },
    );
  }
}
