import 'package:flutter/material.dart';

import '../screens/mobile/mobile_theme.dart';
import '../services/pos_api_service.dart';
import '../state/cart_controller.dart';

/// Phone discount: ৳ or %, quick amounts, Remove. Same rules as the PC till: store policy, and below the buying price
/// the master password is needed (the server checks again). Returns a message to show, or null.
Future<String?> showPhoneDiscount(BuildContext context, PosApiService api, CartController cart) {
  return showDialog<String>(context: context, builder: (_) => _DiscountDialog(api: api, cart: cart));
}

class _DiscountDialog extends StatefulWidget {
  final PosApiService api;
  final CartController cart;
  const _DiscountDialog({required this.api, required this.cart});

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  late bool _pct = widget.cart.isPercentageDiscount;
  late final _ctrl = TextEditingController(
      text: () {
        final v = _pct ? widget.cart.discountPercentage : widget.cart.discountAmount;
        return v > 0 ? v.toStringAsFixed(0) : '';
      }());
  final _pin = TextEditingController();
  bool _needPin = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _pin.dispose();
    super.dispose();
  }

  double get _value => double.tryParse(_ctrl.text.trim()) ?? 0;
  double get _off => _pct ? widget.cart.subtotal * _value / 100 : _value;

  void _apply(double v) {
    final c = widget.cart;
    _pct ? c.setPercentageDiscount(v) : c.setDiscount(v);
  }

  Future<void> _save() async {
    final c = widget.cart;
    if (_value <= 0) return _remove();
    if (_pct && _value > 100 || !_pct && _value > c.subtotal) return setState(() => _error = 'More than the bill.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await widget.api.getDiscountSettings();
      if (_pct && !s.allowPercentageDiscount) return setState(() => _error = 'Percentage discounts are switched off.');
      if (!_pct && !s.allowFixedDiscount) return setState(() => _error = 'Flat discounts are switched off.');
    } catch (_) {/* offline: the server checks again at checkout */}
    try {
      if (c.subtotal - _off < c.costTotal && !widget.api.isMasterUnlocked) {
        if (!_needPin) return setState(() => _needPin = true);
        if (_pin.text.trim().isEmpty) return setState(() => _error = 'Type the master password.');
        try {
          await widget.api.verifyMasterControl(masterPassword: _pin.text.trim());
        } catch (_) {
          return setState(() => _error = 'Wrong master password.');
        }
      }
      _apply(_value);
      if (mounted) Navigator.pop(context, 'Discount −${Zinc.taka(c.discountAmount)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _remove() {
    widget.cart.setDiscount(0);
    widget.cart.setPercentageDiscount(0);
    Navigator.pop(context, 'Discount removed');
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cart;
    final after = (c.subtotal - _off).clamp(0, double.infinity);
    return AlertDialog(
      backgroundColor: Zinc.raised,
      title: Text('Discount', style: TextStyle(color: Zinc.text, fontSize: 17)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Bill ${Zinc.taka(c.subtotal)}', style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular)),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            key: const ValueKey('discount_mode'),
            segments: const [ButtonSegment(value: false, label: Text('৳ Taka')), ButtonSegment(value: true, label: Text('% Percent'))],
            selected: {_pct},
            onSelectionChanged: (s) => setState(() {
              _pct = s.first;
              _ctrl.clear();
              _needPin = false;
            }),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('discount_value'),
            controller: _ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            style: TextStyle(color: Zinc.text, fontSize: 20),
            decoration: InputDecoration(labelText: _pct ? 'Percent off' : 'Taka off', isDense: true),
            onChanged: (_) => setState(() {
              _needPin = false;
              _error = null;
            }),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            for (final v in _pct ? [5, 10, 15, 20] : [50, 100, 200, 500])
              ActionChip(
                key: ValueKey('discount_preset_$v'),
                label: Text(_pct ? '$v%' : '৳$v'),
                onPressed: () => setState(() {
                  _ctrl.text = '$v';
                  _needPin = false;
                  _error = null;
                }),
              ),
          ]),
          if (_value > 0) ...[
            const SizedBox(height: 10),
            Text('Customer pays ${Zinc.taka(after.toDouble())}',
                style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
          ],
          if (_needPin) ...[
            const SizedBox(height: 10),
            Text('This sells below what it cost (${Zinc.taka(c.costTotal)}). Master password needed.',
                style: TextStyle(color: Zinc.error, fontSize: 12)),
            TextField(
                key: const ValueKey('discount_pin'),
                controller: _pin,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Master password', isDense: true),
                onSubmitted: (_) => _save()),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Zinc.error))),
        ]),
      ),
      actions: [
        if (c.discountAmount > 0) TextButton(key: const ValueKey('discount_remove'), onPressed: _remove, child: const Text('Remove')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            key: const ValueKey('discount_save'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
            onPressed: _busy ? null : _save,
            child: Text(_needPin ? 'Authorize' : 'Apply')),
      ],
    );
  }
}
