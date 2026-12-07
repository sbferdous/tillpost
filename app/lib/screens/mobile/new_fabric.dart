import 'package:flutter/material.dart';

import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';

/// "+ New fabric" on the entry and edit pages (owner, 6 Dec 2026): asks the name, adds it to the shop's fabric list
/// (every phone gets it) and returns it; an existing one (any capitals) is returned as written in the list.
Future<String?> addNewFabric(BuildContext context, PosApiService api) async {
  final c = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('New fabric'),
      content: TextField(
        key: const ValueKey('fabric_new_text'),
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(hintText: 'e.g. Denim'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(key: const ValueKey('fabric_new_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Add')),
      ],
    ),
  );
  final n = (name ?? '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
  if (n.isEmpty || !context.mounted) return null;
  final m = ScaffoldMessenger.of(context);
  try {
    await api.refreshAppConfig(); // newest list first: another phone may have added one meanwhile
    final list = AppConfig.instance.fabrics;
    final same = list.where((f) => f.toLowerCase() == n.toLowerCase());
    if (same.isNotEmpty) return same.first;
    await api.saveAppConfig({'products.fabrics': [...list, n]}, by: 'phone');
    return n;
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text('Fabric not added: ${'$e'.replaceAll('PosApiException: ', '')}')));
    return null;
  }
}
