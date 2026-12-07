import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../services/update_service.dart';

/// Strip at the top of every screen when a new version is downloaded and ready (PC: restart, phone: install).
class UpdateBanner extends StatelessWidget {
  final UpdateService? service;
  final bool? android;
  const UpdateBanner({super.key, this.service, this.android});

  @override
  Widget build(BuildContext context) {
    final svc = service ?? UpdateService.instance;
    final isAndroid = android ?? Platform.isAndroid;
    return ValueListenableBuilder<UpdateStatus>(
      valueListenable: svc.status,
      builder: (context, s, _) {
        if (s.release == null || !(s.phase == UpdatePhase.ready || s.phase == UpdatePhase.installing || s.phase == UpdatePhase.failed)) {
          return const SizedBox.shrink();
        }
        final failed = s.phase == UpdatePhase.failed;
        final text = failed
            ? (s.message ?? 'Update failed')
            : 'Tillpost ${s.release!.label} is ready${s.release!.notes.isEmpty ? '' : ' — ${s.release!.notes}'}';
        return Material(
          key: const ValueKey('update_banner'),
          color: failed ? const Color(0xFF451A03) : const Color(0xFF052E16),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Icon(failed ? Icons.error_outline : Icons.system_update_alt,
                    color: failed ? const Color(0xFFF59E0B) : const Color(0xFF22C55E), size: 18),
                const SizedBox(width: 10),
                Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13))),
                if (!failed)
                  FilledButton(
                    key: const ValueKey('btn_apply_update'),
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), visualDensity: VisualDensity.compact),
                    onPressed: s.phase == UpdatePhase.installing
                        ? null
                        : () async {
                            if (isAndroid) {
                              final r = await svc.installAndroid();
                              if (r == 'needs-permission' && context.mounted) {
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
                                    content: Text('Allow "Install unknown apps" for Tillpost, then tap Install again.')));
                              }
                            } else {
                              await svc.applyAndRestart();
                            }
                          },
                    child: Text(s.phase == UpdatePhase.installing ? 'Updating…' : (isAndroid ? 'Install update' : 'Restart & update')),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }
}
