import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/mobile/mobile_theme.dart';

/// Press feedback for anything tappable that isn't a Material button: it sinks to 97 % while held and springs back
/// (120 ms), with a light tick on Android. Keeps the child's own tap handling.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final BorderRadius borderRadius;
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.borderRadius = const BorderRadius.all(Radius.circular(16))});

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: _down ? .97 : 1,
        duration: Zinc.fast,
        curve: Zinc.ease,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: widget.borderRadius,
            onTapDown: widget.onTap == null ? null : (_) => _set(true),
            onTapUp: (_) => _set(false),
            onTapCancel: () => _set(false),
            onTap: widget.onTap == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    widget.onTap!();
                  },
            onLongPress: widget.onLongPress,
            child: widget.child,
          ),
        ),
      );
}

/// A money amount that rolls to its new value (totals, balances) instead of jumping.
class RollingTaka extends StatelessWidget {
  final double value;
  final TextStyle style;
  const RollingTaka(this.value, {super.key, required this.style});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value),
        duration: Zinc.slow,
        curve: Zinc.ease,
        builder: (_, v, _) => Text(Zinc.taka(v.roundToDouble()), style: style),
      );
}

/// Enters once: fades and rises 8 px (a new cart row, a result list). Keyed by the caller so only new ones animate.
class EnterOnce extends StatelessWidget {
  final Widget child;
  final int delayMs;
  const EnterOnce({super.key, required this.child, this.delayMs = 0});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Zinc.mid + Duration(milliseconds: delayMs),
        curve: Interval(delayMs / (220 + delayMs), 1, curve: Zinc.ease),
        builder: (_, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: c)),
        child: child,
      );
}

/// While a list loads: grey card shapes where the rows will be, so the page doesn't jump when they arrive.
/// Still on purpose: an endless shimmer would keep tests (and battery) busy.
class SkeletonList extends StatelessWidget {
  final int rows;
  final double rowHeight;
  const SkeletonList({super.key, this.rows = 6, this.rowHeight = 72});

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(width: w, height: h, decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(6)));
    return ListView.builder(
      key: const ValueKey('skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      itemCount: rows,
      itemBuilder: (_, i) => Container(
        height: rowHeight,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: Zinc.cardBox(),
        child: Row(children: [
          Container(width: 44, height: 44, decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(12))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              bar(140.0 + (i * 37) % 80, 12),
              const SizedBox(height: 8),
              bar(90.0 + (i * 23) % 60, 10),
            ]),
          ),
          bar(56, 14),
        ]),
      ),
    );
  }
}
