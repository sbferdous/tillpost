import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/localization_service.dart';
import '../utils/business_glossary.dart';

class BusinessTermTooltip extends StatelessWidget {
  final String termKey;
  final Widget? child;
  final TextStyle? textStyle;
  final bool showInfoIcon;

  const BusinessTermTooltip({
    super.key,
    required this.termKey,
    this.child,
    this.textStyle,
    this.showInfoIcon = true,
  });

  void _showDetails(BuildContext context, BusinessTerm term, bool isBangla) {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF1F1F23),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (ctx) => _buildDetailContent(ctx, term, isBangla),
      );
    } else {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          contentPadding: const EdgeInsets.all(20),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _buildDetailContent(ctx, term, isBangla, isDialog: true),
          ),
        ),
      );
    }
  }

  Widget _buildDetailContent(BuildContext context, BusinessTerm term, bool isBangla, {bool isDialog = false}) {
    return Padding(
      padding: isDialog ? EdgeInsets.zero : const EdgeInsets.all(20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE11D48).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0xFFE11D48)),
                ),
                child: Text(
                  term.category.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFE11D48),
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20, color: Colors.white70),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            term.termBangla,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          Text(
            term.termEnglish,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.white70,
            ),
          ),
          const Divider(color: Color(0xFF27272A), height: 24),
          Text(
            isBangla ? 'সংজ্ঞা ও ব্যবহার:' : 'Definition & Scope:',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF71717A),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            term.getDefinition(isBangla),
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            term.getDefinition(!isBangla),
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Colors.white60,
              fontStyle: FontStyle.italic,
            ),
          ),
          if (term.erpnextDocType != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF141417),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF2C2C2C)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.hub_outlined, size: 14, color: Colors.white54),
                  const SizedBox(width: 6),
                  Text(
                    '${context.loc.erpnextBackend}: ${term.erpnextDocType}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF27272A),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(isBangla ? 'বুঝেছি' : 'Got it'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final term = BusinessGlossary.find(termKey);
    final loc = LocalizationService();
    final isBangla = loc.isBangla;

    if (term == null) {
      return child ?? Text(termKey, style: textStyle);
    }

    final displayText = term.getDisplayTerm(isBangla);
    final tooltipText = '${term.termEnglish} • ${term.termBangla}\n\n${term.getDefinition(isBangla)}';

    return Tooltip(
      message: tooltipText,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF27272A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF3F3F46)),
        boxShadow: const [
          BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12, height: 1.4),
      child: InkWell(
        onTap: () => _showDetails(context, term, isBangla),
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2.0, vertical: 1.0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              child ??
                  Text(
                    displayText,
                    style: (textStyle ?? const TextStyle(color: Colors.white)).copyWith(
                      decoration: TextDecoration.underline,
                      decorationStyle: TextDecorationStyle.dotted,
                      decorationColor: Colors.white54,
                    ),
                  ),
              if (showInfoIcon) ...[
                const SizedBox(width: 4),
                const Icon(Icons.info_outline, size: 13, color: Colors.white38),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
