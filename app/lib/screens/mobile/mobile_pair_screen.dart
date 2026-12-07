import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../services/pairing.dart';
import '../../services/pos_api_service.dart';
import 'mobile_theme.dart';

/// Scans the desktop login-screen QR and configures server URL, Tailscale routes and token.
class MobilePairScreen extends StatefulWidget {
  final PosApiService apiService;
  final PairingStore store;
  final ValueChanged<PairingInfo> onPaired;

  /// Tests and camera-less platforms skip the preview.
  final bool cameraSupported;

  const MobilePairScreen({
    super.key,
    required this.apiService,
    required this.store,
    required this.onPaired,
    this.cameraSupported = true,
  });

  @override
  State<MobilePairScreen> createState() => MobilePairScreenState();
}

class MobilePairScreenState extends State<MobilePairScreen> {
  MobileScannerController? _scanner;
  bool _working = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (widget.cameraSupported) {
      _scanner = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates, formats: const [BarcodeFormat.qrCode]);
    }
  }

  @override
  void dispose() {
    _scanner?.dispose();
    super.dispose();
  }

  /// Public for tests: handles one scanned QR payload.
  Future<void> handleScan(String raw) async {
    if (_working) return;
    final info = PairingInfo.tryParse(raw);
    if (info == null) {
      setState(() => _message = 'That is not a Tillpost pairing code.');
      return;
    }
    setState(() { _working = true; _message = 'Connecting…'; });
    try {
      await info.applyTo(widget.apiService);
      widget.store.save(info);
      if (!mounted) return;
      setState(() => _message = 'Paired');
      widget.onPaired(info);
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not reach the shop server: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.store.load();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Pair with POS', style: TextStyle(color: Zinc.text, fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text('On the PC, open the login screen and point this camera at the "Pair a phone" QR code.',
          style: TextStyle(color: Zinc.muted)),
      const SizedBox(height: 16),
      SizedBox(
        height: 320,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: Zinc.cardBox(),
          child: _scanner != null
              ? MobileScanner(
                  controller: _scanner,
                  onDetect: (c) {
                    final raw = c.barcodes.firstOrNull?.rawValue;
                    if (raw != null) handleScan(raw);
                  },
                )
              : Center(child: Icon(Icons.qr_code_scanner, color: Zinc.muted, size: 64)),
        ),
      ),
      if (_message != null) ...[
        const SizedBox(height: 12),
        Text(_message!, key: const ValueKey('pair_message'), style: TextStyle(color: Zinc.text)),
      ],
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: Zinc.cardBox(),
        child: Text(
          current == null
              ? 'Not paired yet.'
              : 'Paired: ${current.server ?? 'LAN scanner only'} (${current.env})\nScanner bridge: ${current.lanHost}:${current.lanPort}',
          style: TextStyle(color: Zinc.muted, fontSize: 12),
        ),
      ),
    ]);
  }
}
