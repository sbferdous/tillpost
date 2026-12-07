import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

OverlayEntry? _current;

/// Shows an error in a bubble at the top-right, above every open window (SnackBars hide behind dialogs).
/// The text can be selected and has a Copy button. Stays 20 s, or until closed; a new error replaces the old one.
void showErrorBubble(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _close();
  final text = message.replaceAll('PosApiException: ', '').replaceAll('Exception: ', '');
  _current = OverlayEntry(builder: (_) => _ErrorBubble(text: text, onClose: _close));
  overlay.insert(_current!);
}

void _close() {
  _current?.remove();
  _current = null;
}

class _ErrorBubble extends StatefulWidget {
  final String text;
  final VoidCallback onClose;
  const _ErrorBubble({required this.text, required this.onClose});

  @override
  State<_ErrorBubble> createState() => _ErrorBubbleState();
}

class _ErrorBubbleState extends State<_ErrorBubble> {
  bool _copied = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 20), widget.onClose);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 16;
    return Positioned(
      top: top,
      right: 16,
      child: Material(
        key: const ValueKey('error_bubble'),
        color: const Color(0xFF1F1F23),
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: Color(0xFFE11D48))),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width - 32).clamp(200, 420)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.error_outline, color: Color(0xFFE11D48), size: 18)),
              const SizedBox(width: 10),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  SelectableText(widget.text, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35)),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    key: const ValueKey('error_bubble_copy'),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, foregroundColor: const Color(0xFFA1A1AA)),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: widget.text));
                      if (mounted) setState(() => _copied = true);
                    },
                    icon: Icon(_copied ? Icons.check : Icons.copy, size: 14),
                    label: Text(_copied ? 'Copied' : 'Copy', style: const TextStyle(fontSize: 12)),
                  ),
                ]),
              ),
              IconButton(
                key: const ValueKey('error_bubble_close'),
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16, color: Color(0xFFA1A1AA)),
                onPressed: widget.onClose,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
