import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Finds a Tillpost counter (shop PC or companion laptop) on the phone's current Wi-Fi by probing
/// `<subnet>.1-254:8088/ping`. Whichever counter shares the network is used, so phones need no Tailscale.
class CounterDiscovery {
  final http.Client client;
  final Duration probeTimeout;

  /// Override for tests; default: the phone's private IPv4 networks.
  final Future<List<String>> Function()? prefixes;

  CounterDiscovery({http.Client? client, this.probeTimeout = const Duration(milliseconds: 600), this.prefixes})
      : client = client ?? http.Client();

  /// True when [host] answers like a Tillpost counter.
  Future<bool> isCounter(String host, int port) async {
    try {
      final r = await client.get(Uri.parse('http://$host:$port/ping')).timeout(probeTimeout);
      if (r.statusCode != 200) return false;
      return (jsonDecode(r.body) as Map<String, dynamic>)['app'] == 'Tillpost Retail POS';
    } catch (_) {
      return false;
    }
  }

  /// [preferred] (last counter used) first, then the whole /24 of each Wi-Fi network, 32 probes at a time.
  Future<String?> find({String? preferred, int port = 8088}) async {
    if (preferred != null && preferred.isNotEmpty && await isCounter(preferred, port)) return preferred;
    for (final prefix in await (prefixes ?? _localPrefixes)()) {
      final hosts = [for (var i = 1; i < 255; i++) '$prefix$i'];
      for (var i = 0; i < hosts.length; i += 32) {
        final batch = hosts.sublist(i, i + 32 > hosts.length ? hosts.length : i + 32);
        final hits = await Future.wait(batch.map((h) async => await isCounter(h, port) ? h : null));
        final found = hits.whereType<String>().firstOrNull;
        if (found != null) return found;
      }
    }
    return null;
  }

  static Future<List<String>> _localPrefixes() async {
    final out = <String>[];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final ip = a.address;
          final private = ip.startsWith('192.168.') || ip.startsWith('10.') ||
              RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
          if (!a.isLoopback && private) out.add(ip.substring(0, ip.lastIndexOf('.') + 1));
        }
      }
    } catch (_) {}
    return out.toSet().toList();
  }
}
