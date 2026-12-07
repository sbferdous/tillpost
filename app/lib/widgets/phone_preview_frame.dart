import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Shows the app as a phone would: a 412 x 915 screen (a common Android size) centred in whatever window it gets,
/// scaled down when the window is smaller. Developer preview only (TILLPOST_PHONE_PREVIEW=1).
/// Snapshot on request: create <TILLPOST_HOME>/snap_request and the phone screen is saved as snap.png beside it
/// (works whichever workspace the window is on).
/// Scripted walk-through (tutorial videos): write <TILLPOST_HOME>/steps, one step a line, and it runs them, then
/// creates steps_done. Steps: tap <label|tooltip|key> · tapat <x> <y> (phone points) · type <text> · scroll <dy> ·
/// wait <seconds> · snap <name> (saved as snaps/<name>.png) · reveal <label> (scroll it to the middle) · mark <label>
/// (log where it is, no tap). tap and mark write the button's rectangle (snap pixels) into steps_done.
class PhonePreviewFrame extends StatefulWidget {
  final Widget child;
  static const phone = Size(412, 915);
  const PhonePreviewFrame({super.key, required this.child});

  @override
  State<PhonePreviewFrame> createState() => _PhonePreviewFrameState();
}

class _PhonePreviewFrameState extends State<PhonePreviewFrame> {
  final _shot = GlobalKey();
  Timer? _poll;
  final _dir = Platform.environment['TILLPOST_HOME'];

  @override
  void initState() {
    super.initState();
    if (_dir != null) _poll = Timer.periodic(const Duration(milliseconds: 500), (_) => _maybeSnap());
  }

  bool _running = false;
  int _pointer = 9000;

  Future<void> _runSteps() async {
    final f = File('$_dir/steps');
    if (_running || !f.existsSync()) return;
    _running = true;
    final lines = f.readAsLinesSync();
    f.deleteSync();
    final log = StringBuffer();
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final sp = line.indexOf(' ');
      final cmd = sp < 0 ? line : line.substring(0, sp), arg = sp < 0 ? '' : line.substring(sp + 1);
      try {
        switch (cmd) {
          case 'tap' || 'mark':
            if (_reveal(arg)) await Future<void>.delayed(const Duration(milliseconds: 500)); // half-hidden chip: bring it in
            final r = _find(arg);
            if (r == null) throw 'not found';
            final o = _screen().globalToLocal(r.topLeft) * 1.5, e = _screen().globalToLocal(r.bottomRight) * 1.5; // snap pixels
            log.write('${o.dx.round()} ${o.dy.round()} ${e.dx.round()} ${e.dy.round()} ');
            if (cmd == 'tap') await _tapAt(_find(arg, center: true)!.center);
          case 'tapat':
            final xy = arg.split(' ').map(double.parse).toList();
            await _tapAt(_screen().localToGlobal(Offset(xy[0], xy[1])));
          case 'type':
            final ctx = FocusManager.instance.primaryFocus?.context;
            final st = ctx == null ? null : (ctx is StatefulElement && ctx.state is EditableTextState ? ctx.state as EditableTextState : ctx.findAncestorStateOfType<EditableTextState>());
            if (st == null) throw 'no text field has focus';
            st.updateEditingValue(TextEditingValue(text: arg, selection: TextSelection.collapsed(offset: arg.length)));
          case 'reveal':
            if (!_reveal(arg, centre: true)) throw 'not found';
            await Future<void>.delayed(const Duration(milliseconds: 500));
          case 'scroll':
            await _drag(double.parse(arg));
          case 'wait':
            await Future<void>.delayed(Duration(milliseconds: (double.parse(arg) * 1000).round()));
          case 'snap':
            await WidgetsBinding.instance.endOfFrame;
            Directory('$_dir/snaps').createSync(recursive: true);
            await _save(File('$_dir/snaps/$arg.png'));
        }
        log.writeln('ok $line');
      } catch (e) {
        log.writeln('FAIL $line: $e');
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    File('$_dir/steps_done').writeAsStringSync(log.toString());
    _running = false;
  }

  RenderBox _screen() => _shot.currentContext!.findRenderObject() as RenderBox;

  /// The widget showing this text, tooltip or key on the top screen (route) and inside the phone; the last one wins.
  /// Its button's rectangle (window pixels), or with [center] the label's own box (what to press).
  Rect? _find(String label, {bool center = false}) {
    Rect? found;
    final sb = _screen(), screen = Rect.fromPoints(sb.localToGlobal(Offset.zero), sb.localToGlobal(sb.size.bottomRight(Offset.zero)));
    void visit(Element e) {
      final w = e.widget;
      final hit = (w is Text && (w.data ?? w.textSpan?.toPlainText()) == label) ||
          (w is RichText && w.text.toPlainText() == label) ||
          (w is Tooltip && w.message == label) ||
          (w.key is ValueKey<String> && (w.key as ValueKey<String>).value == label);
      if (hit) {
        final box = e.findRenderObject();
        final route = ModalRoute.of(e);
        if (box is RenderBox && box.attached && box.hasSize && box.size.width > 0 && (route == null || route.isCurrent)) {
          final c = box.localToGlobal(box.size.center(Offset.zero));
          if (screen.contains(c)) {
            var outer = box;
            if (!center) {
              var depth = 0;
              e.visitAncestorElements((a) {
                final aw = a.widget;
                if (aw is InkResponse || aw is ButtonStyleButton || aw is RawChip || aw is ListTile || aw is IconButton ||
                    aw is FloatingActionButton || aw is TextField || aw is SegmentedButton) {
                  final ab = a.findRenderObject();
                  if (ab is RenderBox && ab.hasSize) outer = ab;
                  return false;
                }
                return ++depth < 14;
              });
            }
            found = center ? Rect.fromCenter(center: c, width: 0, height: 0) : outer.localToGlobal(Offset.zero) & outer.size;
          }
        }
      }
      e.visitChildren(visit);
    }
    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }

  /// Scrolls a label that is off screen (e.g. the last chip in a row) into view.
  bool _reveal(String label, {bool centre = false}) {
    Element? hit;
    void visit(Element e) {
      final w = e.widget;
      if ((w is Text && (w.data ?? w.textSpan?.toPlainText()) == label) || (w is Tooltip && w.message == label) ||
          (w.key is ValueKey<String> && (w.key as ValueKey<String>).value == label)) {
        hit = e;
      }
      e.visitChildren(visit);
    }
    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    if (hit == null || Scrollable.maybeOf(hit!) == null) return false;
    Scrollable.ensureVisible(hit!,
        alignment: 0.5,
        alignmentPolicy: centre ? ScrollPositionAlignmentPolicy.explicit : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 300));
    return true;
  }

  Future<void> _tapAt(Offset at) async {
    final id = ++_pointer;
    GestureBinding.instance.handlePointerEvent(PointerDownEvent(pointer: id, position: at, kind: PointerDeviceKind.touch));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    GestureBinding.instance.handlePointerEvent(PointerUpEvent(pointer: id, position: at, kind: PointerDeviceKind.touch));
  }

  Future<void> _drag(double dy) async {
    final id = ++_pointer;
    var at = _screen().localToGlobal(const Offset(206, 520));
    GestureBinding.instance.handlePointerEvent(PointerDownEvent(pointer: id, position: at, kind: PointerDeviceKind.touch));
    const n = 20;
    final k = (_screen().localToGlobal(const Offset(0, 100)).dy - _screen().localToGlobal(Offset.zero).dy) / 100; // window px per phone point
    final step = Offset(0, -dy * k / n);
    for (var i = 0; i < n; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      at += step;
      GestureBinding.instance.handlePointerEvent(PointerMoveEvent(pointer: id, position: at, delta: step, kind: PointerDeviceKind.touch));
    }
    await Future<void>.delayed(const Duration(milliseconds: 120)); // stop before lifting: no fling
    GestureBinding.instance.handlePointerEvent(PointerUpEvent(pointer: id, position: at, kind: PointerDeviceKind.touch));
  }

  Future<void> _save(File to) async {
    final box = _shot.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (box == null) return;
    final image = await box.toImage(pixelRatio: 1.5);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png != null) to.writeAsBytesSync(png.buffer.asUint8List());
  }

  Future<void> _maybeSnap() async {
    unawaited(_runSteps());
    final req = File('$_dir/snap_request');
    if (!req.existsSync()) return;
    req.deleteSync();
    final box = _shot.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (box == null) return;
    final image = await box.toImage(pixelRatio: 1.5);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png != null) File('$_dir/snap.png').writeAsBytesSync(png.buffer.asUint8List());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    const phone = PhonePreviewFrame.phone;
    return ColoredBox(
      color: const Color(0xFF3F3F46),
      child: Center(
        child: FittedBox(
          child: Container(
            width: phone.width + 16,
            height: phone.height + 16,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(36)),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: RepaintBoundary(
                key: _shot,
                child: MediaQuery(
                  data: mq.copyWith(size: phone, padding: const EdgeInsets.only(top: 24), viewPadding: const EdgeInsets.only(top: 24)),
                  child: SizedBox.fromSize(size: phone, child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
