import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import 'package:shopping_list/apps/calendar/ui/grid/grid_metrics.dart';

/// What the horizontal physics read when they act, shared with the grid.
///
/// A [Scrollable] keeps its first physics object for as long as the type does
/// not change, so column geometry handed to a new [DaySnapPhysics] after a
/// pinch would never reach the scroller. It lives here instead, updated by
/// the grid every layout.
class SnapGate {
  /// Off while a pinch or a lift moves the columns freely, so the physics do
  /// not pull them back to a boundary after every frame.
  bool open = true;

  ColumnScale columns = const ColumnScale(viewport: 0, days: GridMetrics.defaultDensity);
}

/// Horizontal physics that come to rest on whole day columns.
///
/// Built on [BouncingScrollPhysics] on every platform: the edge overscroll is
/// what the week pull reads, so it has to exist on Android too. A fling is
/// projected to where friction would stop it and then rounded to a column, so
/// a quick flick travels several days and a slow drag settles on the nearest.
/// With one day across a swipe turns exactly one day, like a page.
class DaySnapPhysics extends BouncingScrollPhysics {
  const DaySnapPhysics({required this.gate, super.parent});

  final SnapGate gate;

  double get _columnWidth => gate.columns.width;

  /// All seven days are on screen: the only travel is the pull.
  bool get _wholeWeek => gate.columns.maxOffset <= 0;

  bool get _paged => gate.columns.days < 1.5;

  @override
  DaySnapPhysics applyTo(ScrollPhysics? ancestor) =>
      DaySnapPhysics(gate: gate, parent: buildParent(ancestor));

  /// Seven days across leave nothing to scroll, but the week still has to
  /// pull — so the drag is always taken.
  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => true;

  /// Overscroll resists harder than stock: the pull is a deliberate gesture,
  /// not a rubber band to play with. With the whole week on screen there is
  /// nothing else a sideways drag could mean, so it gives more.
  @override
  double frictionFactor(double overscrollFraction) {
    final base = _wholeWeek ? 0.7 : 0.42;
    return base * (1 - overscrollFraction) * (1 - overscrollFraction);
  }

  static final SpringDescription _spring =
      SpringDescription.withDampingRatio(mass: 0.5, stiffness: 140, ratio: 1.05);

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final columnWidth = _columnWidth;
    if (position.outOfRange || !gate.open || columnWidth <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final double projected;
    if (_paged) {
      final page = position.pixels / columnWidth;
      final nudge = velocity.abs() < tolerance.velocity ? 0 : (velocity > 0 ? 0.5 : -0.5);
      projected = (page + nudge).round() * columnWidth;
    } else {
      projected = velocity.abs() < tolerance.velocity
          ? position.pixels
          : FrictionSimulation(0.135, position.pixels, velocity).finalX;
    }

    var target = (projected / columnWidth).round() * columnWidth;
    // The last stop is the week's end, which is rarely a whole column away.
    if (projected > position.maxScrollExtent - columnWidth / 2) {
      target = position.maxScrollExtent;
    }
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);

    if ((target - position.pixels).abs() < tolerance.distance &&
        velocity.abs() < tolerance.velocity) {
      return null;
    }
    return ScrollSpringSimulation(
      _spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}
