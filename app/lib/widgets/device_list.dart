import 'package:flutter/material.dart';

import '../services/pos_api_service.dart';

/// Counters and phones that checked in with the shop server: name, build, last seen.
/// An "old build" mark shows who hasn't updated yet.
class DeviceList extends StatefulWidget {
  final PosApiService api;
  final bool bangla;
  const DeviceList({super.key, required this.api, this.bangla = false});

  @override
  State<DeviceList> createState() => _DeviceListState();
}

class _DeviceListState extends State<DeviceList> {
  late Future<List<Map<String, dynamic>>> _devices = widget.api.getDevices();

  String _t(String en, String bn) => widget.bangla ? bn : en;

  static String _ago(String? when) {
    final t = DateTime.tryParse(when ?? '');
    if (t == null) return '';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: Color(0xFFA1A1AA), fontSize: 12);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _devices,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator(color: Color(0xFFE11D48)));
        }
        if (snap.hasError) return Text('${snap.error}', style: muted);
        final devices = snap.data ?? [];
        final newest = devices.fold<int>(0, (m, d) => (d['build'] as num? ?? 0).toInt() > m ? (d['build'] as num).toInt() : m);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  '${_t('Shop server build', 'শপ সার্ভার বিল্ড')}: ${widget.api.serverBuild > 0 ? widget.api.serverBuild : '—'}',
                  style: muted,
                ),
              ),
              TextButton.icon(
                key: const Key('btn_refresh_devices'),
                onPressed: () => setState(() => _devices = widget.api.getDevices()),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(_t('Refresh', 'রিফ্রেশ')),
              ),
            ]),
            if (devices.isEmpty) Text(_t('No device has checked in yet.', 'এখনও কোনো ডিভাইস যুক্ত হয়নি।'), style: muted),
            for (final d in devices)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(d['platform'] == 'android' ? Icons.phone_android : Icons.desktop_windows, color: Colors.white70, size: 20),
                title: Text('${d['name'] ?? d['device_id']}', style: const TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: Text(_ago(d['last_seen']?.toString()), style: muted),
                trailing: Text(
                  'build ${d['build']}${(d['build'] as num? ?? 0) < newest ? '  · ${_t('old build', 'পুরোনো বিল্ড')}' : ''}',
                  style: TextStyle(
                    color: (d['build'] as num? ?? 0) < newest ? const Color(0xFFF59E0B) : const Color(0xFFA1A1AA),
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Phones signed in with a staff PIN (owner, 3 Dec 2026). Remove = that phone must sign in with a PIN again
/// (lost phone, staff left, phone handed to someone else).
class SignedInPhones extends StatefulWidget {
  final PosApiService api;
  final bool bangla;
  /// Phone settings: hide the whole list (and [header]) when the server says this person may not manage phones.
  final bool hideWhenRefused;
  final Widget? header;
  const SignedInPhones({super.key, required this.api, this.bangla = false, this.hideWhenRefused = false, this.header});

  @override
  State<SignedInPhones> createState() => _SignedInPhonesState();
}

class _SignedInPhonesState extends State<SignedInPhones> {
  List<Map<String, dynamic>>? _phones;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await widget.api.listPhones();
      if (mounted) setState(() => (_phones = [for (final p in all) if (p['revoked'] != true) p], _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  String _t(String en, String bn) => widget.bangla ? bn : en;

  Future<void> _remove(Map<String, dynamic> p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_t('Remove ${p['name']}\'s phone?', '${p['name']}-এর ফোন সরাবেন?')),
        content: Text(_t('That phone will have to sign in with a PIN again.', 'ফোনটিতে আবার পিন দিয়ে সাইন ইন করতে হবে।')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_t('Cancel', 'বাতিল'))),
          FilledButton(key: const Key('remove_phone_ok'), onPressed: () => Navigator.pop(c, true), child: Text(_t('Remove', 'সরান'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.revokePhone('${p['device_id']}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    await _load();
  }

  static String _seen(Object? secs) =>
      secs is num && secs > 0 ? _DeviceListState._ago(DateTime.fromMillisecondsSinceEpoch((secs * 1000).round()).toIso8601String()) : '';

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: widget.header == null ? const Color(0xFFA1A1AA) : Theme.of(context).hintColor, fontSize: 12);
    final phones = _phones;
    if (_error != null) return widget.hideWhenRefused ? const SizedBox.shrink() : Text(_error!, style: muted);
    if (phones == null) return const SizedBox(height: 24);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ?widget.header,
      if (phones.isEmpty) Text(_t('No phone is signed in yet.', 'এখনও কোনো ফোনে সাইন ইন করা হয়নি।'), style: muted),
      for (final p in phones)
        ListTile(
          dense: true,
          contentPadding: widget.header == null ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 16),
          // PC settings are drawn dark whatever the theme; the phone follows its theme
          leading: Icon(Icons.phone_android, size: 20, color: widget.header == null ? Colors.white70 : null),
          title: Text('${p['name']}', style: TextStyle(fontSize: 13, color: widget.header == null ? Colors.white : null)),
          subtitle: Text([p['device_name'] ?? '', _seen(p['last_seen'])].where((s) => '$s'.isNotEmpty).join(' · '), style: muted),
          trailing: TextButton(
            key: Key('remove_phone_${p['device_id']}'),
            onPressed: () => _remove(p),
            child: Text(_t('Remove', 'সরান'), style: const TextStyle(color: Color(0xFFF87171))),
          ),
        ),
    ]);
  }
}
