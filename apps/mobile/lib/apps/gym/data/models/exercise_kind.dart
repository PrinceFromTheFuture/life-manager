import 'package:shopping_list/core/util/load.dart';

/// How a movement is measured.
///
/// Taken from the types Hevy and Strong actually log: loaded reps, bodyweight
/// reps, assisted reps (less help is harder), time, distance, and a height.
enum ExerciseKind {
  weightReps,
  reps,
  assisted,
  duration,
  distance,
  height;

  static ExerciseKind parse(String? raw) => switch (raw) {
        'reps' => reps,
        'assisted' => assisted,
        'duration' => duration,
        'distance' => distance,
        'height' => height,
        _ => weightReps,
      };

  String get code => switch (this) {
        weightReps => 'weight_reps',
        reps => 'reps',
        assisted => 'assisted',
        duration => 'duration',
        distance => 'distance',
        height => 'height',
      };

  /// The word on a chip and under an exercise name.
  String get label => switch (this) {
        weightReps => 'Weight',
        reps => 'Reps',
        assisted => 'Assisted',
        duration => 'Time',
        distance => 'Distance',
        height => 'Height',
      };

  bool get usesWeight => this == weightReps || this == assisted;

  bool get usesReps =>
      this == weightReps || this == reps || this == assisted;

  /// Loaded bar work counts toward the day's kilograms. Assistance, a
  /// bodyweight rep, a plank, a run, and a jump do not.
  bool get countsTowardVolume => this == weightReps;
}

/// Clock and distance labels. Storage stays in whole seconds and meters.
abstract final class MeasureFormat {
  static String clock(int seconds) {
    if (seconds < 0) seconds = 0;
    final m = seconds ~/ 60;
    final s = seconds % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      final min = m % 60;
      return '$h:${min.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    if (m == 0) return '${s}s';
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String distance(int meters) {
    if (meters < 1000) return '$meters m';
    final whole = meters ~/ 1000;
    final tenth = (meters % 1000) ~/ 100;
    if (tenth == 0) return '$whole km';
    return '$whole.$tenth km';
  }

  static String height(int mm) {
    final cm = mm / 10;
    if (mm % 10 == 0) return '${mm ~/ 10} cm';
    return '${cm.toStringAsFixed(1)} cm';
  }

  static String performed({
    required ExerciseKind kind,
    required int reps,
    required int weightG,
    int durationS = 0,
    int distanceM = 0,
    int heightMm = 0,
  }) =>
      switch (kind) {
        ExerciseKind.weightReps => '${Load.format(weightG)} × $reps',
        ExerciseKind.reps => '$reps reps',
        ExerciseKind.assisted => '${Load.format(weightG)} assist × $reps',
        ExerciseKind.duration => clock(durationS),
        ExerciseKind.distance => durationS <= 0
            ? distance(distanceM)
            : '${distance(distanceM)} · ${clock(durationS)}',
        ExerciseKind.height =>
          reps > 1 ? '${height(heightMm)} × $reps' : height(heightMm),
      };

  static String length(int seconds) {
    if (seconds < 60) return 'under a minute';
    final m = (seconds / 60).round();
    if (m < 60) return 'about $m min';
    final h = m ~/ 60;
    final rem = m % 60;
    if (rem == 0) return 'about $h h';
    return 'about $h h $rem min';
  }
}
