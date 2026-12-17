import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';

/// One set, in the order it was done, reduced to what the score needs.
class EffortSet {
  const EffortSet({
    this.reps = 0,
    this.weightG = 0,
    this.durationS = 0,
    this.distanceM = 0,
    this.heightMm = 0,
  });

  final int reps;
  final int weightG;
  final int durationS;
  final int distanceM;
  final int heightMm;
}

/// Raw is the sum of the sets. Actual weights later sets more, because the
/// same work is harder once you are tired.
class SessionScore {
  const SessionScore({required this.raw, required this.actual});

  final double raw;
  final double actual;

  static const zero = SessionScore(raw: 0, actual: 0);
}

/// How this session compares with the previous one of the same movement.
enum EffortDirection { up, flat, down }

class EffortComparison {
  const EffortComparison({required this.raw, required this.actual});

  final EffortDirection raw;
  final EffortDirection actual;

  String get line => switch ((raw, actual)) {
        (EffortDirection.up, EffortDirection.up) =>
          'Up. The finish was harder.',
        (EffortDirection.up, EffortDirection.flat) =>
          'More work. The finish held.',
        (EffortDirection.up, EffortDirection.down) =>
          'More work. Easier finish.',
        (EffortDirection.flat, EffortDirection.up) =>
          'Same work. Harder finish.',
        (EffortDirection.flat, EffortDirection.flat) =>
          'Level with last time.',
        (EffortDirection.flat, EffortDirection.down) =>
          'Same work. Easier finish.',
        (EffortDirection.down, EffortDirection.up) =>
          'Less on paper. Harder finish.',
        (EffortDirection.down, EffortDirection.flat) =>
          'Down. The finish held.',
        (EffortDirection.down, EffortDirection.down) =>
          'Down from last time.',
      };
}

abstract final class Effort {
  /// First set weighs 1. Last set weighs 2. A single set weighs 1.
  static double positionWeight(int index, int count) {
    if (count <= 1) return 1;
    return 1 + index / (count - 1);
  }

  static double magnitude(ExerciseKind kind, EffortSet set) =>
      switch (kind) {
        ExerciseKind.weightReps => set.weightG * set.reps / 1000,
        ExerciseKind.reps => set.reps.toDouble(),
        // Less assistance scores higher. Zero assist is just the reps.
        ExerciseKind.assisted =>
          set.reps / (1 + set.weightG / LoadGrams.perKg),
        ExerciseKind.duration => set.durationS.toDouble(),
        ExerciseKind.distance => set.distanceM.toDouble(),
        ExerciseKind.height => set.heightMm / 10,
      };

  static SessionScore score(ExerciseKind kind, List<EffortSet> sets) {
    var raw = 0.0;
    var actual = 0.0;
    for (var i = 0; i < sets.length; i++) {
      final m = magnitude(kind, sets[i]);
      raw += m;
      actual += m * positionWeight(i, sets.length);
    }
    return SessionScore(raw: raw, actual: actual);
  }

  /// A move under 2% is noise, not a change.
  static EffortComparison? compare(SessionScore before, SessionScore now) {
    if (before.raw == 0 && before.actual == 0) return null;
    return EffortComparison(
      raw: _direction(before.raw, now.raw),
      actual: _direction(before.actual, now.actual),
    );
  }

  static EffortDirection _direction(double before, double now) {
    if (before == 0) {
      if (now == 0) return EffortDirection.flat;
      return now > 0 ? EffortDirection.up : EffortDirection.down;
    }
    final delta = (now - before) / before.abs();
    if (delta > 0.02) return EffortDirection.up;
    if (delta < -0.02) return EffortDirection.down;
    return EffortDirection.flat;
  }
}

/// Local so effort.dart does not import the load formatter.
abstract final class LoadGrams {
  static const double perKg = 1000;
}
