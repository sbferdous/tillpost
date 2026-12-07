import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import '../mobile/mobile_theme.dart';
import 'studio_picture.dart';

/// Edited pictures from Studios waiting for a person: newest first, all products or one ([itemCode]).
class StudioReviewList extends StatefulWidget {
  final PosApiService api;
  final String? itemCode;
  final VoidCallback? onChanged;
  const StudioReviewList({super.key, required this.api, this.itemCode, this.onChanged});

  @override
  State<StudioReviewList> createState() => _StudioReviewListState();
}

class _StudioReviewListState extends State<StudioReviewList> {
  List<Map<String, dynamic>>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final items = await widget.api.getReviewQueue(itemCode: widget.itemCode);
      if (mounted) setState(() => (_items = items, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(int index) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StudioReviewScreen(api: widget.api, items: _items!, start: index)));
    if (changed == true) widget.onChanged?.call();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null) {
      return Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : Text(_error!, style: TextStyle(color: Zinc.error)));
    }
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Nothing to review. Edited pictures appear here after Studios on the laptop has worked on the photos.',
              textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 180, childAspectRatio: 4 / 5.9, crossAxisSpacing: 8, mainAxisSpacing: 8),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final o = items[i];
          return InkWell(
            key: ValueKey('studio_review_${o['output_id']}'),
            onTap: () => _open(i),
            borderRadius: BorderRadius.circular(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AspectRatio(
                aspectRatio: 4 / 5,
                child: ClipRRect(borderRadius: BorderRadius.circular(8), child: StudioPicture(api: widget.api, kind: 'output', id: '${o['output_id']}')),
              ),
              const SizedBox(height: 4),
              Text('${o['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.text, fontSize: 12)),
              Text(_label(o), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.muted, fontSize: 11)),
            ]),
          );
        },
      ),
    );
  }
}

String _label(Map<String, dynamic> o) {
  const channels = {'website': 'Website', 'post': 'Post', 'story': 'Story', 'square': 'Square'};
  return [channels['${o['channel']}'] ?? '${o['channel']}', if ('${o['look'] ?? ''}'.isNotEmpty) '${o['look']}', if (o['engine'] == 'comfyui') 'AI scene']
      .join(' · ');
}

/// One picture at a time: before (the photo taken) and after (Studios' edit), then approve, add, reject or ask for more.
class StudioReviewScreen extends StatefulWidget {
  final PosApiService api;
  final List<Map<String, dynamic>> items;
  final int start;
  const StudioReviewScreen({super.key, required this.api, required this.items, this.start = 0});

  @override
  State<StudioReviewScreen> createState() => _StudioReviewScreenState();
}

class _StudioReviewScreenState extends State<StudioReviewScreen> {
  late final List<Map<String, dynamic>> _left = List.of(widget.items);
  late int _i = widget.start.clamp(0, widget.items.length - 1);
  bool _showBefore = false, _busy = false, _changed = false;
  String? _error;

  Map<String, dynamic> get _o => _left[_i];

  Future<void> _decide(String action, {String? look, String? prompt}) async {
    setState(() => (_busy = true, _error = null));
    try {
      await widget.api.decideOutput('${_o['output_id']}', action, look: look, prompt: prompt);
      _changed = true;
      if (!mounted) return;
      if (action == 'more') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Asked Studios for new versions. They appear here when ready.')));
      } else {
        setState(() {
          _left.removeAt(_i);
          if (_i >= _left.length) _i = _left.length - 1;
          _showBefore = false;
        });
        if (_left.isEmpty) Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askMore() async {
    List<Map<String, dynamic>> looks = const [];
    try {
      looks = (await widget.api.getLooks()).where((l) => l['enabled'] == true).toList();
    } catch (_) {}
    if (!mounted) return;
    final ask = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Zinc.card,
      builder: (_) => _MoreSheet(looks: looks, look: '${_o['look'] ?? ''}'),
    );
    if (ask != null) await _decide('more', look: ask.$1, prompt: ask.$2);
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final before = ((o['before'] as List?) ?? const []).cast<Map>();
    final onWebsite = o['channel'] == 'website';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(
          title: Text('${o['name']}', overflow: TextOverflow.ellipsis),
          actions: [
            Center(child: Text('${_i + 1} / ${_left.length}', style: const TextStyle(fontFeatures: Zinc.tabular))),
            IconButton(onPressed: _i > 0 ? () => setState(() => (_i--, _showBefore = false)) : null, icon: const Icon(Icons.chevron_left)),
            IconButton(onPressed: _i < _left.length - 1 ? () => setState(() => (_i++, _showBefore = false)) : null, icon: const Icon(Icons.chevron_right)),
          ],
        ),
        body: Column(children: [
          if (_busy) LinearProgressIndicator(color: Zinc.accent, minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(children: [
              Expanded(child: Text(_label(o), style: TextStyle(color: Zinc.muted, fontSize: 12))),
              if (before.isNotEmpty)
                SegmentedButton<bool>(
                  key: const ValueKey('studio_before_after'),
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: true, label: Text('Before')), ButtonSegment(value: false, label: Text('After'))],
                  selected: {_showBefore},
                  onSelectionChanged: (s) => setState(() => _showBefore = s.first),
                ),
            ]),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: GestureDetector(
                // hold to see the photo as taken; let go to see the edit
                onLongPressStart: before.isEmpty ? null : (_) => setState(() => _showBefore = true),
                onLongPressEnd: before.isEmpty ? null : (_) => setState(() => _showBefore = false),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 4 / 5,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: _showBefore && before.isNotEmpty
                          ? StudioPicture(key: ValueKey('b${before.first['shot_id']}'), api: widget.api, kind: 'shot', id: '${before.first['shot_id']}', size: 'view', fit: BoxFit.contain)
                          : StudioPicture(key: ValueKey('a${o['output_id']}'), api: widget.api, kind: 'output', id: '${o['output_id']}', size: 'view', fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(_error!, style: TextStyle(color: Zinc.error))),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Column(children: [
                Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('studio_approve'),
                      style: FilledButton.styleFrom(backgroundColor: Zinc.ok, minimumSize: const Size.fromHeight(48)),
                      onPressed: _busy ? null : () => _decide('approve'),
                      icon: const Icon(Icons.check),
                      label: Text(onWebsite ? 'Use on website' : 'Approve'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('studio_reject'),
                      style: OutlinedButton.styleFrom(foregroundColor: Zinc.text, minimumSize: const Size.fromHeight(48)),
                      onPressed: _busy ? null : () => _decide('reject'),
                      icon: const Icon(Icons.close),
                      label: const Text('Reject'),
                    ),
                  ),
                ]),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: TextButton.icon(
                      key: const ValueKey('studio_approve_add'),
                      onPressed: _busy ? null : () => _decide('approve_add'),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Add as extra photo'),
                    ),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      key: const ValueKey('studio_more'),
                      onPressed: _busy ? null : _askMore,
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('More versions'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Pick a look and/or type an own background; returns (look, prompt).
class _MoreSheet extends StatefulWidget {
  final List<Map<String, dynamic>> looks;
  final String look;
  const _MoreSheet({required this.looks, required this.look});
  @override
  State<_MoreSheet> createState() => _MoreSheetState();
}

class _MoreSheetState extends State<_MoreSheet> {
  late String _look = widget.look;
  final _prompt = TextEditingController();

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('More versions', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 4),
            Text('Pick a look, or describe the background you want for this one picture.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final l in widget.looks)
                ChoiceChip(label: Text('${l['label'] ?? l['name']}'), selected: _look == l['name'], onSelected: (_) => setState(() => _look = '${l['name']}')),
            ]),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('studio_more_prompt'),
              controller: _prompt,
              maxLines: 2,
              style: TextStyle(color: Zinc.text),
              decoration: const InputDecoration(labelText: 'Own background (optional)', hintText: 'e.g. on a jute mat with a few marigolds'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('studio_more_send'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(44)),
              onPressed: () => Navigator.of(context).pop((_look, _prompt.text.trim())),
              child: const Text('Ask Studios'),
            ),
          ]),
        ),
      );
}
