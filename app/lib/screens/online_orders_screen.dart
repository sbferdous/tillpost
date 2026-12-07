import 'dart:async';

import 'package:flutter/material.dart';

import '../services/pos_api_service.dart';
import '../services/scan_beep.dart';
import 'mobile/mobile_theme.dart';

Future<void> openOnlineOrders(BuildContext context, PosApiService api) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OnlineOrdersScreen(apiService: api)));

/// Orders from the website. Their pieces are held until staff finish the order (it becomes a sale) or cancel it.
class OnlineOrdersScreen extends StatefulWidget {
  final PosApiService apiService;
  const OnlineOrdersScreen({super.key, required this.apiService});

  @override
  State<OnlineOrdersScreen> createState() => _OnlineOrdersScreenState();
}

class _OnlineOrdersScreenState extends State<OnlineOrdersScreen> {
  String _status = 'open';
  List<Map<String, dynamic>>? _orders;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.apiService.getWebOrders(status: _status);
      if (mounted) setState(() => (_orders = (r['orders'] as List).cast<Map<String, dynamic>>(), _error = null));
    } catch (e) {
      if (mounted) setState(() => (_error = '$e', _orders ??= []));
    }
  }

  Future<void> _do(Future<Map<String, dynamic>> Function() call, String done) async {
    setState(() => _busy = true);
    try {
      await call();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  /// One line of text from staff (courier note, cancel reason); null = backed out.
  Future<String?> _ask(String title, String hint, String action, {bool required = false}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(key: const ValueKey('oo_text'), controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Back')),
          FilledButton(
            key: const ValueKey('oo_text_ok'),
            onPressed: () => required && c.text.trim().isEmpty ? null : Navigator.pop(ctx, c.text.trim()),
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Future<void> _sent(Map<String, dynamic> o) async {
    final note = await _ask('Handed to the courier', 'Courier and tracking number', 'Mark sent');
    if (note != null) await _do(() => widget.apiService.updateWebOrder('${o['order']}', 'Sent', note: note), 'Marked as sent.');
  }

  Future<void> _cancel(Map<String, dynamic> o) async {
    final prepaid = o['payment'] != 'COD';
    final reason = await _ask(
        'Cancel this order?', prepaid ? 'Reason (the ${o['payment']} payment must be refunded by hand)' : 'Reason (fake order, customer changed mind…)',
        'Cancel order', required: true);
    if (reason != null) await _do(() => widget.apiService.cancelWebOrder('${o['order']}', reason), 'Order cancelled. The pieces are back on sale.');
  }

  Future<void> _done(Map<String, dynamic> o) async {
    final total = Zinc.taka((o['total'] as num).toDouble());
    final charge = (o['delivery_charge'] as num?)?.toDouble() ?? 0;
    var addDelivery = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Paid and delivered?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(o['payment'] == 'COD'
                ? 'This records a cash sale of $total. Press it only when the money has reached the shop.'
                : 'This records a ${o['payment']} sale of $total (TrxID ${o['trx_id']}).'),
            if (charge > 0)
              CheckboxListTile(
                key: const ValueKey('oo_add_delivery'),
                contentPadding: EdgeInsets.zero,
                value: addDelivery,
                onChanged: (v) => setD(() => addDelivery = v ?? false),
                title: Text('We delivered it: add ${Zinc.taka(charge)} delivery'),
                subtitle: const Text('Leave off when the courier kept the delivery charge.'),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not yet')),
            FilledButton(key: const ValueKey('oo_done_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Record the sale')),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _do(() => widget.apiService.completeWebOrder('${o['order']}', addDelivery: addDelivery), 'Sale recorded.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        title: const Text('Online orders'),
        actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load)],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'open', label: Text('To do')),
                ButtonSegment(value: 'Done', label: Text('Done')),
                ButtonSegment(value: 'Cancelled', label: Text('Cancelled')),
              ],
              selected: {_status},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                setState(() => (_status = s.first, _orders = null));
                _load();
              },
            ),
          ),
        ),
      ),
      body: orders == null
          ? Center(child: CircularProgressIndicator(color: Zinc.accent))
          : RefreshIndicator(
              color: Zinc.accent,
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(12), children: [
                if (_busy) LinearProgressIndicator(color: Zinc.accent, minHeight: 2),
                if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: TextStyle(color: Zinc.error))),
                if (orders.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 60),
                    child: Center(child: Text(_status == 'open' ? 'No website orders waiting.' : 'Nothing here yet.', style: TextStyle(color: Zinc.muted))),
                  ),
                for (final o in orders) _card(o),
              ]),
            ),
    );
  }

  Widget _card(Map<String, dynamic> o) {
    final status = '${o['status']}';
    final open = const ['New', 'Confirmed', 'Sent'].contains(status);
    final lines = (o['lines'] as List).cast<Map<String, dynamic>>();
    final small = TextStyle(color: Zinc.muted, fontSize: 12);
    return Card(
      key: ValueKey('oo_${o['order']}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${o['customer_name']}', style: TextStyle(color: Zinc.text, fontSize: 15, fontWeight: FontWeight.bold))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: status == 'New' ? Zinc.accent : Zinc.raised, borderRadius: BorderRadius.circular(6)),
              child: Text(status, style: TextStyle(color: Zinc.text, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          ]),
          SelectableText('${o['phone']} · ${o['address']}', style: small),
          const SizedBox(height: 8),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text('${(l['qty'] as num).toStringAsFixed(0)} × ${l['item_name']}', style: TextStyle(color: Zinc.text))),
                Text(Zinc.taka((l['amount'] as num).toDouble()), style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular)),
              ]),
            ),
          Divider(color: Zinc.border),
          Row(children: [
            Expanded(
              child: Text(
                [
                  o['payment'] == 'COD' ? 'Cash on delivery' : '${o['payment']} · TrxID ${o['trx_id']}',
                  if ((o['delivery_charge'] as num) > 0) 'delivery ${Zinc.taka((o['delivery_charge'] as num).toDouble())}',
                  '${o['web_order_id']}',
                ].join(' · '),
                style: small,
              ),
            ),
            Text(Zinc.taka((o['total'] as num).toDouble()),
                style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
          ]),
          if ('${o['note']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Note: ${o['note']}', style: small)),
          if (open) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (status == 'New')
                FilledButton(
                  key: ValueKey('oo_confirm_${o['order']}'),
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                  onPressed: _busy ? null : () => _do(() => widget.apiService.updateWebOrder('${o['order']}', 'Confirmed'), 'Order confirmed.'),
                  child: const Text('Confirm'),
                ),
              if (status == 'Confirmed')
                FilledButton(
                  key: ValueKey('oo_sent_${o['order']}'),
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                  onPressed: _busy ? null : () => _sent(o),
                  child: const Text('Mark sent'),
                ),
              if (status != 'New')
                OutlinedButton(
                  key: ValueKey('oo_done_${o['order']}'),
                  onPressed: _busy ? null : () => _done(o),
                  child: const Text('Paid & done'),
                ),
              TextButton(
                key: ValueKey('oo_cancel_${o['order']}'),
                onPressed: _busy ? null : () => _cancel(o),
                child: Text('Cancel order', style: TextStyle(color: Zinc.error)),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// Entry to the inbox, with the number of new orders nobody has confirmed yet.
class OnlineOrdersButton extends StatefulWidget {
  final PosApiService apiService;
  const OnlineOrdersButton({super.key, required this.apiService});

  @override
  State<OnlineOrdersButton> createState() => _OnlineOrdersButtonState();
}

class _OnlineOrdersButtonState extends State<OnlineOrdersButton> {
  int _new = 0;
  bool _counted = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _count();
    _poll = Timer.periodic(const Duration(minutes: 1), (_) => _count());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    try {
      final n = ((await widget.apiService.getWebOrders(status: 'New'))['new_count'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      // A new order arrived since the last look (not on the first count after opening the screen).
      if (_counted && n > _new) {
        ScanBeep.ok();
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(n - _new == 1 ? 'New online order' : '${n - _new} new online orders'),
          action: SnackBarAction(label: 'Open', onPressed: () => openOnlineOrders(context, widget.apiService).then((_) => _count())),
        ));
      }
      setState(() {
        _new = n;
        _counted = true;
      });
    } catch (_) {
      // Offline or an older server: the button still opens the inbox, which shows the error.
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        key: const ValueKey('btn_online_orders'),
        icon: const Icon(Icons.public, size: 16),
        label: Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('Online orders'),
          if (_new > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: Zinc.accent, borderRadius: BorderRadius.circular(10)),
              child: Text('$_new new', style: TextStyle(color: Zinc.onAccent, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          ],
        ]),
        onPressed: () async {
          await openOnlineOrders(context, widget.apiService);
          _count();
        },
      );
}
