import 'package:flutter/services.dart';

/// Groups an unformatted amount the Bangladeshi way: 100000 -> 1,00,000; 1234567.5 -> 12,34,567.5.
String formatBdAmountText(String raw) {
  final parts = raw.split('.');
  final whole = parts[0];
  var grouped = whole;
  if (whole.length > 3) {
    var rest = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    grouped = '${groups.join(',')},${whole.substring(whole.length - 3)}';
  }
  return parts.length > 1 ? '$grouped.${parts[1]}' : grouped;
}

/// "৳ 1,25,000" / "−৳ 2,000": whole taka, Bangladeshi grouping (same look as Finance and Reports).
String taka(num v) => '${v < 0 ? '−' : ''}৳ ${formatBdAmountText(v.abs().toStringAsFixed(0))}';

/// Short form for tight spots (calendar cells): ৳850 · ৳68.4k · ৳1.25L · ৳2.1Cr.
String takaShort(num v) {
  final a = v.abs().toDouble(), s = v < 0 ? '−' : '';
  String f(double x) => x >= 100 ? x.toStringAsFixed(0) : x.toStringAsFixed(x >= 10 ? 1 : 2).replaceFirst(RegExp(r'\.?0+$'), '');
  if (a >= 1e7) return '$s৳${f(a / 1e7)}Cr';
  if (a >= 1e5) return '$s৳${f(a / 1e5)}L';
  if (a >= 1e3) return '$s৳${f(a / 1e3)}k';
  return '$s৳${a.toStringAsFixed(0)}';
}

/// Reads a (possibly comma-grouped) amount; blank or invalid input reads as 0.
double parseBdAmount(String text) => double.tryParse(text.replaceAll(',', '').trim()) ?? 0.0;

/// As-you-type thousands separators for money fields (digits plus up to 2 decimals).
class BdAmountInputFormatter extends TextInputFormatter {
  const BdAmountInputFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text.replaceAll(',', '');
    if (raw.isEmpty) return const TextEditingValue();
    if (!RegExp(r'^\d*\.?\d{0,2}$').hasMatch(raw)) return oldValue;

    final formatted = formatBdAmountText(raw);
    // Keep the cursor after the same number of digits (counted from the end) as before regrouping.
    final cursor = newValue.selection.end.clamp(0, newValue.text.length);
    final charsAfter = newValue.text.substring(cursor).replaceAll(',', '').length;
    var pos = formatted.length;
    for (var seen = 0; pos > 0 && seen < charsAfter; pos--) {
      if (formatted[pos - 1] != ',') seen++;
    }
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: pos));
  }
}
