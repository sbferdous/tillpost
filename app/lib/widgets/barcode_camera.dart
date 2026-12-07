import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/scan_filter.dart';

/// Line barcodes only: a hang tag's website QR is never read.
const barcodeFormats = [
  BarcodeFormat.code128,
  BarcodeFormat.code39,
  BarcodeFormat.code93,
  BarcodeFormat.ean13,
  BarcodeFormat.ean8,
  BarcodeFormat.upcA,
  BarcodeFormat.upcE,
  BarcodeFormat.itf,
  BarcodeFormat.codabar,
];

MobileScannerController barcodeController() =>
    MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates, formats: barcodeFormats);

/// Live camera that reads only barcodes in the visible preview (the whole camera picture is shown, nothing is cropped away), and waits [pause] after each read (no double scans).
class BarcodeCamera extends StatefulWidget {
  final MobileScannerController controller;
  final ValueChanged<String> onCode;
  final Duration pause;
  const BarcodeCamera({super.key, required this.controller, required this.onCode, this.pause = const Duration(milliseconds: 1200)});

  @override
  State<BarcodeCamera> createState() => _BarcodeCameraState();
}

class _BarcodeCameraState extends State<BarcodeCamera> {
  DateTime _last = DateTime(2000);

  void _detect(BarcodeCapture cap) {
    final now = DateTime.now();
    if (now.difference(_last) < widget.pause) return;
    final code = cap.barcodes.map((b) => b.rawValue).whereType<String>().map((c) => c.trim()).where((c) => c.isNotEmpty && !isWebLink(c)).firstOrNull;
    if (code == null) return;
    _last = now;
    widget.onCode(code);
  }

  // Fills the strip (BoxFit.cover). It may read a barcode just outside the visible part; that is fine since only line
  // barcodes are read (the hang tag's QR is ignored). A scanWindow on a small strip read nothing on the phone (build 52).
  @override
  Widget build(BuildContext context) => MobileScanner(controller: widget.controller, fit: BoxFit.cover, onDetect: _detect);
}
