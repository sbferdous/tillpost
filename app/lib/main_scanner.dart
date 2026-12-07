import 'package:flutter/material.dart';
import 'screens/mobile_scanner_screen.dart';

void main() {
  runApp(const TillpostScannerApp());
}

class TillpostScannerApp extends StatelessWidget {
  const TillpostScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tillpost Scanner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF09090B),
        cardColor: const Color(0xFF1F1F23),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFE11D48),
          onPrimary: Colors.white,
          surface: Color(0xFF141417),
          onSurface: Colors.white,
          outline: Color(0xFF27272A),
        ),
      ),
      home: const MobileScannerScreen(),
    );
  }
}
