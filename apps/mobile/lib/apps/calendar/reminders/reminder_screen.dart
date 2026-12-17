import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:intl/intl.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:shopping_list/apps/calendar/data/clock.dart';
import 'package:shopping_list/apps/calendar/data/models/place_mark.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_plan.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_service.dart';
import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/calendar/ui/grid/grid_metrics.dart';
import 'package:shopping_list/apps/calendar/ui/navigate_open.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/stamp_ink.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/app_icon.dart';

/// The moment before an event, full screen.
///
/// The event's mark is the hero, stamped on a disc of its own ink that slowly
/// turns. Behind it the same ink bleeds into the night; where the blooms sit
/// and how they drift is seeded by the event, so no two reminders look alike
/// and the same one always looks the same. Rings press out from the disc like
/// a stamp coming down.
class ReminderScreen extends ConsumerStatefulWidget {
  const ReminderScreen({super.key, required this.payload});

  final ReminderPayload payload;

  static Route<void> route(ReminderPayload payload) => PageRouteBuilder<void>(
        opaque: true,
        settings: RouteSettings(name: 'reminder:${payload.key}'),
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (context, _, __) => NightTheme(child: ReminderScreen(payload: payload)),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      );

  @override
  ConsumerState<ReminderScreen> createState() => _ReminderScreenState();
}

class _ReminderScreenState extends ConsumerState<ReminderScreen> with TickerProviderStateMixin {
  late final _Inks _inks = _Inks.of(widget.payload);

  /// One full drift of the blooms; every frequency is a whole multiple, so
  /// the loop never shows a seam.
  late final AnimationController _drift =
      AnimationController(vsync: this, duration: const Duration(seconds: 36));

  /// One stamp beat.
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  late final AnimationController _enter = AnimationController.unbounded(vsync: this);

  Timer? _clock;
  DateTime _now = DateTime.now();
  bool _closing = false;

  ReminderPayload get _p => widget.payload;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _drift.value = 0.18;
      _beat.value = 0.35;
      _enter.value = 1;
      return;
    }
    if (!_drift.isAnimating) _drift.repeat();
    if (!_beat.isAnimating) _beat.repeat();
    if (_enter.value == 0) {
      _enter.animateWith(SpringSimulation(GridMetrics.candidate, 0, 1, 0));
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _drift.dispose();
    _beat.dispose();
    _enter.dispose();
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    super.dispose();
  }

  ReminderService get _service => ref.read(reminderServiceProvider);

  Future<void> _close({String? message}) async {
    if (_closing) return;
    _closing = true;
    await _service.releaseLockScreen();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (message != null) {
      final host = paperSnackNavigatorKey.currentContext;
      if (host != null && host.mounted) showPaperSnack(host, message: message);
    }
  }

  Future<void> _dismiss() async {
    unawaited(HapticFeedback.mediumImpact());
    await _service.dismiss(_p);
    await _close();
  }

  Future<void> _snooze() async {
    unawaited(HapticFeedback.selectionClick());
    await _service.snooze(_p);
    final until = DateTime.now().add(ReminderService.snoozeFor);
    await _close(message: 'Snoozed until ${Clock.minutes(until.hour * 60 + until.minute)}');
  }

  Future<void> _directions() async {
    final id = _p.placeId;
    if (id == null) return;
    final place = await ref.read(calendarRepositoryProvider).place(id);
    if (place == null) return;
    await _service.dismiss(_p);
    await NavigateOpen.to(place);
    await _close();
  }

  /// "in 9 min", "Now", "Started 4 min ago".
  String get _countdown {
    final until = _p.startsAt.difference(_now);
    if (until.inSeconds > 59) {
      final minutes = (until.inSeconds / 60).ceil();
      if (minutes < 60) return 'in $minutes min';
      final hours = minutes ~/ 60;
      final rest = minutes % 60;
      if (hours < 24) return rest == 0 ? 'in $hours h' : 'in $hours h $rest min';
      return 'Tomorrow, ${DateFormat('HH:mm').format(_p.startsAt)}';
    }
    if (until.inSeconds > -60) return 'Now';
    if (_now.isBefore(_p.endsAt)) return 'Started ${-until.inMinutes} min ago';
    return 'Ended';
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final mark = p.iconId == null ? null : PlaceMark.byId(p.iconId);
    final size = MediaQuery.sizeOf(context);
    final disc = math.min(168.0, size.width * 0.42);

    Widget rise(double delay, Widget child) => AnimatedBuilder(
          animation: _enter,
          builder: (context, child) {
            final t = ((_enter.value - delay) / (1 - delay)).clamp(0.0, 1.0);
            return Opacity(
              opacity: t,
              child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
            );
          },
          child: child,
        );

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_service.releaseLockScreen());
      },
      child: Scaffold(
        backgroundColor: Night.ground,
        body: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(painter: _Bloom(inks: _inks, drift: _drift)),
            ),
            const RepaintBoundary(child: CustomPaint(painter: _Grain())),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.xl, Space.md, Space.xl, Space.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    rise(
                      0,
                      Row(
                        children: [
                          AppIcon(
                            SolarIcons.BellBing,
                            size: 15,
                            color: _inks.base,
                          ),
                          const SizedBox(width: Space.sm),
                          Expanded(
                            child: Text(
                              [
                                if (p.snoozed) 'SNOOZED' else 'REMINDER',
                                if (!p.snoozed) _leadLabel(p.lead),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Type.eyebrow.copyWith(color: Night.bone.withValues(alpha: 0.78)),
                            ),
                          ),
                          Text(
                            DateFormat('HH:mm').format(_now),
                            style: Type.monoBold.copyWith(color: Night.bone, fontSize: 15),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(flex: 3),
                    Center(
                      child: _Hero(
                        inks: _inks,
                        icon: mark?.icon ?? SolarIcons.BellBing,
                        size: disc,
                        drift: _drift,
                        beat: _beat,
                        enter: _enter,
                      ),
                    ),
                    const Spacer(flex: 2),
                    rise(
                      0.25,
                      Text(
                        _countdown,
                        textAlign: TextAlign.center,
                        style: Type.display.copyWith(
                          fontSize: 22,
                          letterSpacing: -0.2,
                          color: _inks.base,
                          fontVariations: const [
                            FontVariation('wght', 560),
                            FontVariation('wdth', 100),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.sm),
                    rise(
                      0.32,
                      Semantics(
                        header: true,
                        child: Text(
                          p.title,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Type.display.copyWith(
                            fontSize: size.width < 360 ? 38 : 46,
                            height: 0.98,
                            letterSpacing: -1.4,
                            color: Night.bone,
                            fontVariations: const [
                              FontVariation('wght', 680),
                              FontVariation('wdth', 78),
                              FontVariation('opsz', 96),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.md),
                    rise(
                      0.4,
                      Text(
                        '${DateFormat('EEE d MMM').format(p.startsAt)} · '
                        '${Clock.span(p.startsAt, p.durationMinutes)}',
                        textAlign: TextAlign.center,
                        style: Type.mono.copyWith(color: Night.mist, fontSize: 13.5),
                      ),
                    ),
                    if (p.placeTitle != null) ...[
                      const SizedBox(height: Space.md),
                      rise(
                        0.46,
                        Center(
                          child: _PlaceChip(
                            label: p.placeTitle!,
                            icon: mark?.icon ?? SolarIcons.MapPoint,
                            ink: _inks.base,
                            onTap: p.placeId == null ? null : _directions,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(flex: 3),
                    rise(
                      0.55,
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: _Action(
                              label: '10 min',
                              icon: SolarIcons.AlarmSleep,
                              semantics: 'Snooze 10 minutes',
                              fill: Night.bone.withValues(alpha: 0.1),
                              ink: Night.bone,
                              onTap: _snooze,
                            ),
                          ),
                          const SizedBox(width: Space.sm),
                          Expanded(
                            flex: 3,
                            child: _Action(
                              label: 'Dismiss',
                              semantics: 'Dismiss',
                              fill: Night.bone,
                              ink: Night.ink,
                              onTap: _dismiss,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _leadLabel(int lead) => switch (lead) {
        0 => 'AT THE START',
        _ when lead % 1440 == 0 => '${lead ~/ 1440} DAY BEFORE',
        _ when lead % 60 == 0 => '${lead ~/ 60} H BEFORE',
        _ => '$lead MIN BEFORE',
      };
}

/// The event's ink and the companions its bloom is mixed from.
class _Inks {
  const _Inks({
    required this.base,
    required this.warm,
    required this.cool,
    required this.deep,
    required this.seed,
  });

  factory _Inks.of(ReminderPayload payload) {
    final seed = ReminderPlan.idFor(payload.key);
    final random = math.Random(seed);
    final base = payload.inkId == null ? Night.bone : StampInk.byId(payload.inkId).dark;
    final hsl = HSLColor.fromColor(base);
    // Bone has no hue of its own; a little saturation turns its bloom
    // pearlescent instead of grey.
    final saturation = math.max(hsl.saturation, 0.2);
    final shift = 16 + random.nextDouble() * 24;
    final turn = random.nextBool() ? 1.0 : -1.0;
    Color tone(double hue, double ds, double dl) => hsl
        .withHue((hsl.hue + hue) % 360)
        .withSaturation((saturation + ds).clamp(0.0, 1.0))
        .withLightness((hsl.lightness + dl).clamp(0.0, 1.0))
        .toColor();
    return _Inks(
      base: base,
      warm: tone(shift * turn, 0.12, 0.02),
      cool: tone(-shift * 0.8 * turn, 0.04, -0.12),
      deep: Color.lerp(tone(shift * 1.6 * turn, 0.1, -0.2), Night.ground, 0.35)!,
      seed: seed,
    );
  }

  final Color base;
  final Color warm;
  final Color cool;
  final Color deep;
  final int seed;
}

class _Blob {
  const _Blob({
    required this.color,
    required this.alpha,
    required this.anchor,
    required this.orbit,
    required this.speed,
    required this.phase,
    required this.radius,
  });

  final Color color;
  final double alpha;
  final Offset anchor;
  final Offset orbit;

  /// Whole turns per drift, so the loop closes.
  final (int, int) speed;
  final Offset phase;
  final double radius;
}

/// Ink bleeding into the night behind the hero.
class _Bloom extends CustomPainter {
  _Bloom({required this.inks, required this.drift})
      : _blobs = _blobsFor(inks),
        super(repaint: drift);

  final _Inks inks;
  final Animation<double> drift;
  final List<_Blob> _blobs;

  static List<_Blob> _blobsFor(_Inks inks) {
    final random = math.Random(inks.seed ^ 0x5bd1e995);
    double between(double a, double b) => a + random.nextDouble() * (b - a);
    int turns() => (random.nextBool() ? 1 : -1) * (1 + random.nextInt(2));
    final colors = [inks.base, inks.warm, inks.cool, inks.deep, inks.warm];
    return [
      for (var i = 0; i < colors.length; i++)
        _Blob(
          color: colors[i],
          alpha: i == 0 ? 0.5 : between(0.26, 0.42),
          anchor: Offset(between(0.18, 0.82), between(0.18, 0.5)),
          orbit: Offset(between(0.06, 0.2), between(0.04, 0.14)),
          speed: (turns(), turns()),
          phase: Offset(between(0, math.pi * 2), between(0, math.pi * 2)),
          radius: between(0.55, 0.95),
        ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = drift.value * math.pi * 2;
    final reach = size.shortestSide;
    for (final blob in _blobs) {
      final center = Offset(
        size.width * (blob.anchor.dx + blob.orbit.dx * math.sin(t * blob.speed.$1 + blob.phase.dx)),
        size.height * (blob.anchor.dy + blob.orbit.dy * math.cos(t * blob.speed.$2 + blob.phase.dy)),
      );
      final radius = reach * blob.radius * (1 + 0.07 * math.sin(t * 2 + blob.phase.dx));
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              blob.color.withValues(alpha: blob.alpha),
              blob.color.withValues(alpha: blob.alpha * 0.35),
              blob.color.withValues(alpha: 0),
            ],
            stops: const [0, 0.45, 1],
          ).createShader(rect),
      );
    }
    // The night comes back up under the words and the buttons.
    final full = Offset.zero & size;
    canvas.drawRect(
      full,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00070708), Color(0x33070708), Color(0xE6070708), Night.ground],
          stops: [0, 0.42, 0.78, 1],
        ).createShader(full),
    );
  }

  @override
  bool shouldRepaint(_Bloom old) => old.inks.seed != inks.seed;
}

/// A fine tooth over the bloom, as if printed on paper.
class _Grain extends CustomPainter {
  const _Grain();

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(7);
    final points = [
      for (var i = 0; i < 2600; i++)
        Offset(random.nextDouble() * size.width, random.nextDouble() * size.height),
    ];
    canvas.drawPoints(
      PointMode.points,
      points,
      Paint()
        ..color = const Color(0x0DFFFFFF)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_Grain old) => false;
}

/// The mark on its turning disc, with the rings it presses out.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.inks,
    required this.icon,
    required this.size,
    required this.drift,
    required this.beat,
    required this.enter,
  });

  final _Inks inks;
  final SolarIconData icon;
  final double size;
  final Animation<double> drift;
  final Animation<double> beat;
  final Animation<double> enter;

  @override
  Widget build(BuildContext context) {
    final extent = size * 2.1;
    return SizedBox(
      width: extent,
      height: extent,
      child: AnimatedBuilder(
        animation: Listenable.merge([drift, beat, enter]),
        builder: (context, _) {
          final pulse = math.pow(1 - beat.value, 3).toDouble();
          final scale = (0.72 + 0.28 * enter.value) * (1 + 0.035 * pulse);
          return Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(extent),
                painter: _Rings(
                  color: inks.base,
                  beat: beat.value,
                  from: size / 2,
                  to: extent / 2,
                  count: 3,
                  strength: enter.value.clamp(0.0, 1.0),
                ),
              ),
              Transform.scale(
                scale: scale,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(
                      colors: [inks.base, inks.warm, inks.base, inks.cool, inks.base],
                      transform: GradientRotation(drift.value * math.pi * 4),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: inks.base.withValues(alpha: 0.38 + 0.2 * pulse),
                        blurRadius: 70,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: Container(
                    margin: EdgeInsets.all(size * 0.06),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        center: const Alignment(-0.35, -0.45),
                        colors: [
                          Color.lerp(inks.base, Night.bone, 0.32)!,
                          inks.base,
                          Color.lerp(inks.base, inks.deep, 0.5)!,
                        ],
                        stops: const [0, 0.55, 1],
                      ),
                    ),
                    child: Center(
                      child: SolarIcon(
                        icon,
                        weight: SolarIconWeight.bold,
                        size: size * 0.4,
                        color: Night.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Rings extends CustomPainter {
  const _Rings({
    required this.color,
    required this.beat,
    required this.from,
    required this.to,
    required this.count,
    required this.strength,
  });

  final Color color;
  final double beat;
  final double from;
  final double to;
  final int count;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    for (var i = 0; i < count; i++) {
      final p = (beat + i / count) % 1;
      final eased = Curves.easeOutCubic.transform(p);
      final radius = from + (to - from) * eased;
      final alpha = math.pow(1 - p, 2) * 0.55 * strength;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 + 2.5 * (1 - p)
          ..color = color.withValues(alpha: alpha.toDouble()),
      );
    }
  }

  @override
  bool shouldRepaint(_Rings old) => old.beat != beat || old.strength != strength;
}

class _PlaceChip extends StatelessWidget {
  const _PlaceChip({
    required this.label,
    required this.icon,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final SolarIconData icon;
  final Color ink;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: onTap == null ? label : 'Directions to $label',
      excludeSemantics: true,
      child: Material(
        color: Night.bone.withValues(alpha: 0.08),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md + 2, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, size: 16, color: ink),
                const SizedBox(width: Space.sm),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.item.copyWith(fontSize: 15, color: Night.bone),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: Space.sm),
                  const AppIcon(SolarIcons.Routing, size: 16, color: Night.mist),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.label,
    required this.semantics,
    required this.fill,
    required this.ink,
    required this.onTap,
    this.icon,
  });

  final String label;
  final String semantics;
  final Color fill;
  final Color ink;
  final VoidCallback onTap;
  final SolarIconData? icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Material(
        color: fill,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 64,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, size: 22, color: ink),
                  const SizedBox(width: Space.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.button.copyWith(fontSize: 19, color: ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
