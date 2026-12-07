import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';

/// Bangladesh VAT rates a product can carry. VAT is added on top of the selling price at checkout.
const vatRates = [0.0, 5.0, 7.5, 10.0, 15.0];

String vatLabel(double r) => r == 0 ? 'No VAT' : 'VAT ${r % 1 == 0 ? r.toStringAsFixed(0) : r}%';

/// One-tap VAT choice for a product (and all its sizes/colours).
class VatPicker extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  const VatPicker({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('VAT (added on top of the selling price)', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final r in vatRates)
              ChoiceChip(
                key: ValueKey('vat_$r'),
                label: Text(vatLabel(r)),
                selected: value == r,
                showCheckmark: false,
                selectedColor: Zinc.accent,
                backgroundColor: Zinc.raised,
                side: BorderSide(color: Zinc.border),
                labelStyle: TextStyle(color: value == r ? Zinc.text : Zinc.muted),
                onSelected: (_) => onChanged(r),
              ),
          ]),
        ],
      );
}
