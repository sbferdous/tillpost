import 'package:flutter/material.dart';
import 'barcode_camera.dart';

/// A one-barcode camera page (the product's tag).
Future<String?> scanWithCamera(BuildContext context) => Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));

class _ScanPage extends StatefulWidget {
  const _ScanPage();
  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final _scanner = barcodeController();
  bool _done = false;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Scan the product’s barcode')),
        body: BarcodeCamera(
          controller: _scanner,
          onCode: (v) {
            if (_done) return;
            _done = true;
            Navigator.of(context).pop(v);
          },
        ),
      );
}
