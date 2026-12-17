import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';

/// A saved session: movements, in order, each with its sets and rest.
class Routine {
  const Routine({
    this.id,
    required this.name,
    this.sort = 0,
    this.moves = const [],
  });

  final int? id;
  final String name;
  final int sort;
  final List<RoutineMove> moves;

  int get setCount =>
      moves.fold<int>(0, (sum, move) => sum + move.targets.length);

  /// Work plus the rest that follows every set. Duration movements use
  /// their planned time. Everything else assumes about 40 seconds of work.
  int get estimatedSeconds {
    var seconds = 0;
    for (final move in moves) {
      for (final target in move.targets) {
        final work = move.kind == ExerciseKind.duration
            ? (target.durationS ?? 30)
            : 40;
        seconds += work + move.restS;
      }
    }
    return seconds;
  }
}

class RoutineMove {
  const RoutineMove({
    this.id,
    required this.exerciseId,
    required this.exerciseName,
    this.kind = ExerciseKind.weightReps,
    this.restS = 90,
    this.targets = const [],
  });

  final int? id;
  final int exerciseId;
  final String exerciseName;
  final ExerciseKind kind;
  final int restS;
  final List<RoutineTarget> targets;
}

class RoutineTarget {
  const RoutineTarget({
    this.reps,
    this.weightG,
    this.durationS,
    this.distanceM,
    this.heightMm,
  });

  final int? reps;
  final int? weightG;
  final int? durationS;
  final int? distanceM;
  final int? heightMm;

  String line(ExerciseKind kind) => MeasureFormat.performed(
        kind: kind,
        reps: reps ?? 0,
        weightG: weightG ?? 0,
        durationS: durationS ?? 0,
        distanceM: distanceM ?? 0,
        heightMm: heightMm ?? 0,
      );
}
