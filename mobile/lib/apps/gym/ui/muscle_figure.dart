import 'package:flutter/material.dart';

import 'package:shopping_list/apps/gym/data/models/muscle.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/tokens.dart';

/// A schematic body. The working muscle is iron; the rest of the figure is
/// a bone line. Original, so it can sit in the night plates without looking
/// like a textbook plate dropped onto the screen.
class MuscleFigure extends StatefulWidget {
  const MuscleFigure({
    super.key,
    this.primary = const [],
    this.secondary = const [],
    this.height = 96,
  });

  final List<Muscle> primary;
  final List<Muscle> secondary;
  final double height;

  @override
  State<MuscleFigure> createState() => _MuscleFigureState();
}

class _MuscleFigureState extends State<MuscleFigure>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.primary.isNotEmpty) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(MuscleFigure old) {
    super.didUpdateWidget(old);
    if (widget.primary.isEmpty) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final back = figureFacesBack(widget.primary);
    final width = widget.height * 0.62;

    Widget paint(double t) => CustomPaint(
          size: Size(width, widget.height),
          painter: _FigurePainter(
            primary: widget.primary.toSet(),
            secondary: widget.secondary.toSet(),
            back: back,
            pulse: t,
            iron: context.thermal.carbon,
          ),
        );

    if (reduce || widget.primary.isEmpty) return paint(1);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) => paint(0.55 + _pulse.value * 0.45),
    );
  }
}

class _FigurePainter extends CustomPainter {
  _FigurePainter({
    required this.primary,
    required this.secondary,
    required this.back,
    required this.pulse,
    required this.iron,
  });

  final Set<Muscle> primary;
  final Set<Muscle> secondary;
  final bool back;
  final double pulse;
  final Color iron;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 80;
    final sy = size.height / 140;
    canvas.save();
    canvas.scale(sx, sy);

    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = HomePalette.bone.withValues(alpha: 0.55);
    final limb = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = HomePalette.bone.withValues(alpha: 0.4);

    canvas.drawCircle(const Offset(40, 14), 8, outline);
    canvas.drawLine(const Offset(40, 22), const Offset(40, 28), limb);
    _torso(canvas, outline);
    _arm(canvas, limb, left: true);
    _arm(canvas, limb, left: false);
    _leg(canvas, limb, left: true);
    _leg(canvas, limb, left: false);

    for (final muscle in Muscle.values) {
      final on = primary.contains(muscle)
          ? iron.withValues(alpha: pulse)
          : secondary.contains(muscle)
              ? iron.withValues(alpha: 0.28)
              : null;
      if (on == null) continue;
      final paint = Paint()..color = on;
      for (final rect in _regions(muscle, back)) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(3)),
          paint,
        );
      }
    }

    canvas.restore();
  }

  void _torso(Canvas canvas, Paint paint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(26, 28, 28, 52),
        const Radius.circular(8),
      ),
      paint,
    );
  }

  void _arm(Canvas canvas, Paint paint, {required bool left}) {
    final x = left ? 16.0 : 56.0;
    canvas.drawLine(Offset(left ? 26 : 54, 34), Offset(x + 4, 46), paint);
    canvas.drawLine(Offset(x + 4, 46), Offset(x + 4, 72), paint);
  }

  void _leg(Canvas canvas, Paint paint, {required bool left}) {
    final x = left ? 33.0 : 47.0;
    canvas.drawLine(Offset(x, 80), Offset(x, 112), paint);
    canvas.drawLine(Offset(x, 112), Offset(x, 132), paint);
  }

  List<Rect> _regions(Muscle muscle, bool back) => switch (muscle) {
        Muscle.chest => back
            ? const []
            : const [
                Rect.fromLTWH(29, 34, 10, 9),
                Rect.fromLTWH(41, 34, 10, 9),
              ],
        Muscle.shoulders => const [
            Rect.fromLTWH(22, 28, 8, 7),
            Rect.fromLTWH(50, 28, 8, 7),
          ],
        Muscle.biceps => back
            ? const []
            : const [
                Rect.fromLTWH(16, 40, 6, 12),
                Rect.fromLTWH(58, 40, 6, 12),
              ],
        Muscle.triceps => back
            ? const [
                Rect.fromLTWH(16, 40, 6, 12),
                Rect.fromLTWH(58, 40, 6, 12),
              ]
            : const [],
        Muscle.forearms => const [
            Rect.fromLTWH(15, 56, 5, 12),
            Rect.fromLTWH(60, 56, 5, 12),
          ],
        Muscle.back => back
            ? const [
                Rect.fromLTWH(30, 32, 20, 16),
              ]
            : const [],
        Muscle.lats => back
            ? const [
                Rect.fromLTWH(24, 40, 10, 18),
                Rect.fromLTWH(46, 40, 10, 18),
              ]
            : const [],
        Muscle.abs => back
            ? const []
            : const [
                Rect.fromLTWH(34, 48, 5, 6),
                Rect.fromLTWH(41, 48, 5, 6),
                Rect.fromLTWH(34, 56, 5, 6),
                Rect.fromLTWH(41, 56, 5, 6),
                Rect.fromLTWH(34, 64, 5, 6),
                Rect.fromLTWH(41, 64, 5, 6),
              ],
        Muscle.obliques => back
            ? const []
            : const [
                Rect.fromLTWH(27, 50, 5, 18),
                Rect.fromLTWH(48, 50, 5, 18),
              ],
        Muscle.glutes => back
            ? const [
                Rect.fromLTWH(30, 74, 9, 8),
                Rect.fromLTWH(41, 74, 9, 8),
              ]
            : const [],
        Muscle.quads => back
            ? const []
            : const [
                Rect.fromLTWH(30, 84, 8, 22),
                Rect.fromLTWH(42, 84, 8, 22),
              ],
        Muscle.hamstrings => back
            ? const [
                Rect.fromLTWH(30, 86, 8, 20),
                Rect.fromLTWH(42, 86, 8, 20),
              ]
            : const [],
        Muscle.calves => const [
            Rect.fromLTWH(31, 114, 6, 14),
            Rect.fromLTWH(43, 114, 6, 14),
          ],
      };

  @override
  bool shouldRepaint(_FigurePainter old) =>
      old.pulse != pulse ||
      old.back != back ||
      old.iron != iron ||
      old.primary != primary ||
      old.secondary != secondary;
}
