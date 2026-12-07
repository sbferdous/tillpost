import 'package:flutter/material.dart';

import '../../models/settings_models.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';

/// Settings → Shop → "Shop details": what receipts show (name, phone, address, return policy).
/// Same server call as the PC's Settings; the server lets only the owner change it.
class ShopDetailsPage extends StatefulWidget {
  final PosApiService api;
  const ShopDetailsPage({super.key, required this.api});

  @override
  State<ShopDetailsPage> createState() => _ShopDetailsPageState();
}

class _ShopDetailsPageState extends State<ShopDetailsPage> {
  ShopInfoModel? _info;
  final _c = {for (final k in _fields.keys) k: TextEditingController()};
  String? _error;
  bool _saving = false;

  static const _fields = {
    'shop_name': 'Shop name',
    'phone': 'Phone',
    'address_line1': 'Address',
    'address_line2': 'Address (second line)',
    'city': 'City',
    'return_policy': 'Return policy (printed on receipts)',
  };

  @override
  void initState() {
    super.initState();
    widget.api.getShopInfo().then((i) {
      if (!mounted) return;
      final v = {'shop_name': i.shopName, 'phone': i.phone, 'address_line1': i.addressLine1, 'address_line2': i.addressLine2, 'city': i.city, 'return_policy': i.returnPolicy};
      for (final e in v.entries) {
        _c[e.key]!.text = e.value;
      }
      setState(() => _info = i);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    });
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final i = _info!;
    setState(() => (_saving = true, _error = null));
    try {
      // email/website/country are sent back unchanged so the save never blanks them
      await widget.api.updateShopInfo({
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'email': i.email, 'website': i.website, 'tax_id': i.taxId, 'country': i.country,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shop details')),
      body: _info == null && _error == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              for (final e in _fields.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    key: ValueKey('shop_${e.key}'),
                    controller: _c[e.key],
                    maxLines: e.key == 'return_policy' ? 4 : 1,
                    keyboardType: e.key == 'phone' ? TextInputType.phone : TextInputType.text,
                    decoration: InputDecoration(labelText: e.value),
                  ),
                ),
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              FilledButton(
                key: const ValueKey('shop_save'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _saving || _info == null ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ]),
    );
  }
}

/// Settings → Shop → "Discount rules": the biggest discount a cashier can give, and when a manager must approve.
class DiscountRulesPage extends StatefulWidget {
  final PosApiService api;
  const DiscountRulesPage({super.key, required this.api});

  @override
  State<DiscountRulesPage> createState() => _DiscountRulesPageState();
}

class _DiscountRulesPageState extends State<DiscountRulesPage> {
  DiscountSettingsModel? _d;
  final _maxPct = TextEditingController(), _maxFlat = TextEditingController();
  final _askPct = TextEditingController(), _askFlat = TextEditingController(), _presets = TextEditingController();
  String? _error;
  bool _saving = false;

  static String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  @override
  void initState() {
    super.initState();
    widget.api.getDiscountSettings().then((d) {
      if (!mounted) return;
      _maxPct.text = _n(d.maxPercentageDiscount);
      _maxFlat.text = formatBdAmountText(_n(d.maxFlatDiscount));
      _askPct.text = _n(d.managerApprovalPctThreshold);
      _askFlat.text = formatBdAmountText(_n(d.managerApprovalAmountThreshold));
      _presets.text = d.presetPercentages.map(_n).join(', ');
      setState(() => _d = d);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    });
  }

  @override
  void dispose() {
    for (final c in [_maxPct, _maxFlat, _askPct, _askFlat, _presets]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final maxPct = double.tryParse(_maxPct.text.trim()), askPct = double.tryParse(_askPct.text.trim());
    final presets = [for (final p in _presets.text.split(RegExp(r'[,\s]+'))) ?double.tryParse(p)].where((p) => p > 0 && p <= 100).toList();
    if (maxPct == null || askPct == null || maxPct < 0 || maxPct > 100 || askPct < 0 || askPct > 100) {
      return setState(() => _error = 'Percentages are numbers from 0 to 100.');
    }
    setState(() => (_saving = true, _error = null));
    try {
      // only the fields on this page: the server keeps the rest (special offers, switches)
      await widget.api.updateDiscountSettings({
        'max_percentage_discount': maxPct,
        'max_flat_discount': parseBdAmount(_maxFlat.text),
        'manager_approval_pct_threshold': askPct,
        'manager_approval_amount_threshold': parseBdAmount(_askFlat.text),
        if (presets.isNotEmpty) 'preset_percentages': presets,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  Widget _field(TextEditingController c, String label, String key, {bool money = false, String? help}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: ValueKey(key),
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: money ? const [BdAmountInputFormatter()] : null,
          decoration: InputDecoration(labelText: label, prefixText: money ? '৳ ' : null, suffixText: money ? null : '%', helperText: help),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Discount rules')),
      body: _d == null && _error == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              _field(_maxPct, 'Biggest discount allowed', 'disc_max_pct'),
              _field(_maxFlat, 'Biggest discount allowed (taka)', 'disc_max_flat', money: true),
              _field(_askPct, 'Manager must approve above', 'disc_ask_pct', help: '0 = never ask'),
              _field(_askFlat, 'Manager must approve above (taka)', 'disc_ask_flat', money: true, help: '0 = never ask'),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  key: const ValueKey('disc_presets'),
                  controller: _presets,
                  decoration: const InputDecoration(labelText: 'Quick discount buttons (%)', helperText: 'For example: 5, 10, 15, 20'),
                ),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              FilledButton(
                key: const ValueKey('disc_save'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _saving || _d == null ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ]),
    );
  }
}
