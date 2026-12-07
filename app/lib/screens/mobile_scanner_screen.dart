import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';

/// Standalone Minimum MVP Android Scanner Screen.
/// 
/// Workflow:
/// OPEN -> Connect to Tillpost PC over local Wi-Fi -> Camera opens immediately ->
/// Scan Code-128 / EAN barcode -> Beep / visual confirmation -> Send barcode to PC POS ->
/// PC Tillpost receives the scan exactly like a USB barcode scanner.
class MobileScannerScreen extends StatefulWidget {
  const MobileScannerScreen({super.key});

  @override
  State<MobileScannerScreen> createState() => _MobileScannerScreenState();
}

class _MobileScannerScreenState extends State<MobileScannerScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
    torchEnabled: false,
  );

  final TextEditingController _ipController = TextEditingController(text: '192.168.0.100');
  String _pcIp = '192.168.0.100';
  int _pcPort = 8088;
  bool _isConnected = false;
  bool _isCheckingConnection = false;
  String? _lastScannedBarcode;
  String? _statusMessage;
  bool _showFlashSuccess = false;
  DateTime? _lastScanTime;

  Timer? _heartbeatTimer;

  @override
  void initState() {
    super.initState();
    _checkPcConnection();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) _checkPcConnection(silent: true);
    });
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    _scannerController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _checkPcConnection({bool silent = false}) async {
    if (!silent) {
      setState(() => _isCheckingConnection = true);
    }
    try {
      final uri = Uri.parse('http://$_pcIp:$_pcPort/ping');
      final res = await http.get(uri).timeout(const Duration(milliseconds: 1500));
      if (res.statusCode == 200) {
        if (mounted) {
          setState(() {
            _isConnected = true;
            _statusMessage = 'Connected to Tillpost';
            _isCheckingConnection = false;
          });
        }
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isConnected = false;
        _isCheckingConnection = false;
        if (!silent) {
          _statusMessage = 'Disconnected from PC POS ($_pcIp:$_pcPort)';
        }
      });
    }
  }

  Future<void> _sendBarcodeToPc(String barcode) async {
    final now = DateTime.now();
    // 1.2 second debounce to prevent camera flutter
    if (_lastScanTime != null &&
        now.difference(_lastScanTime!).inMilliseconds < 1200 &&
        _lastScannedBarcode == barcode) {
      return;
    }

    _lastScanTime = now;
    _lastScannedBarcode = barcode;

    // Haptic & Sound confirmation
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.click);

    setState(() {
      _showFlashSuccess = true;
      _statusMessage = 'Sending $barcode...';
    });

    try {
      final uri = Uri.parse('http://$_pcIp:$_pcPort/scan');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'barcode': barcode}),
          )
          .timeout(const Duration(seconds: 3));

      if (response.statusCode == 200) {
        if (mounted) {
          setState(() {
            _isConnected = true;
            _statusMessage = '✅ Transmitted to POS: $barcode';
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _statusMessage = '⚠️ POS returned ${response.statusCode}';
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnected = false;
          _statusMessage = '❌ Failed to reach PC: $e';
        });
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 600), () {
        if (mounted) {
          setState(() => _showFlashSuccess = false);
        }
      });
    }
  }

  void _showConfigureDialog() {
    _ipController.text = _pcIp;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: const Text('Connect to Tillpost PC', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter the LAN IP of Owner\'s PC (shown on POS screen):',
              style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ipController,
              style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
              decoration: const InputDecoration(
                labelText: 'PC IP Address',
                labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                hintText: 'e.g. 192.168.1.15',
                hintStyle: TextStyle(color: Color(0xFF555555)),
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.wifi, color: Color(0xFFE11D48)),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Port: 8088 (LAN Barcode Receiver)',
              style: TextStyle(color: Color(0xFF777777), fontSize: 11),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            onPressed: () {
              final newIp = _ipController.text.trim();
              if (newIp.isNotEmpty) {
                setState(() => _pcIp = newIp);
                Navigator.pop(ctx);
                _checkPcConnection();
              }
            },
            child: const Text('Connect', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Live Camera Preview
          MobileScanner(
            controller: _scannerController,
            onDetect: (BarcodeCapture capture) {
              for (final barcode in capture.barcodes) {
                final raw = barcode.rawValue;
                if (raw != null && raw.isNotEmpty) {
                  _sendBarcodeToPc(raw);
                  break;
                }
              }
            },
          ),

          // 2. Optical Target Overlay & Scanner Reticle
          Center(
            child: Container(
              width: 280,
              height: 180,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _showFlashSuccess
                      ? const Color(0xFF4CAF50)
                      : (_isConnected ? const Color(0xFFE11D48) : Colors.amber),
                  width: 2.5,
                ),
                borderRadius: BorderRadius.circular(12),
                color: _showFlashSuccess
                    ? const Color(0xFF4CAF50).withOpacity(0.2)
                    : Colors.transparent,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Center laser aim line
                  Container(
                    height: 1.5,
                    width: 240,
                    color: _showFlashSuccess
                        ? const Color(0xFF4CAF50)
                        : const Color(0xFFE11D48).withOpacity(0.7),
                  ),
                  Positioned(
                    bottom: 8,
                    child: Text(
                      'ALIGN BARCODE (CODE-128 / EAN)',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.7),
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. Top Header Bar (HUD)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 8,
                left: 16,
                right: 16,
                bottom: 12,
              ),
              color: Colors.black.withOpacity(0.8),
              child: Row(
                children: [
                  const Icon(Icons.qr_code_scanner, color: Color(0xFFE11D48), size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'TILLPOST SCANNER',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            letterSpacing: 1.0,
                          ),
                        ),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isConnected ? const Color(0xFF4CAF50) : Colors.red,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _isConnected ? 'PC Connected: $_pcIp' : 'PC Offline',
                              style: TextStyle(
                                color: _isConnected
                                    ? const Color(0xFF4CAF50)
                                    : const Color(0xFFE57373),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Torch / Flashlight',
                    icon: const Icon(Icons.flash_on, color: Colors.white),
                    onPressed: () => _scannerController.toggleTorch(),
                  ),
                  IconButton(
                    tooltip: 'Configure PC IP',
                    icon: const Icon(Icons.settings, color: Colors.white),
                    onPressed: _showConfigureDialog,
                  ),
                ],
              ),
            ),
          ),

          // 4. Bottom Scan Result HUD
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 14,
                bottom: MediaQuery.of(context).padding.bottom + 14,
              ),
              color: Colors.black.withOpacity(0.85),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_statusMessage != null)
                    Text(
                      _statusMessage!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _statusMessage!.startsWith('✅')
                            ? const Color(0xFF4CAF50)
                            : (_statusMessage!.startsWith('❌')
                                ? Colors.redAccent
                                : Colors.white),
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          _lastScannedBarcode != null
                              ? 'Last: $_lastScannedBarcode'
                              : 'Aim camera at garment tag',
                          style: const TextStyle(
                            color: Color(0xFFA1A1AA),
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _checkPcConnection,
                        child: Text(
                          _isCheckingConnection ? 'Checking...' : 'Retry Link',
                          style: const TextStyle(color: Color(0xFFE11D48), fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
