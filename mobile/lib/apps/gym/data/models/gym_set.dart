import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/muscle.dart';

/// One set on a day pass.
///
/// The day *is* the session — there is no separate session row. [occurredAt]
/// falling on a calendar day is what groups sets onto that pass.
class GymSet {
  const GymSet({
    this.id,
    required this.exerciseId,
    required this.occurredAt,
    required this.reps,
    required this.weightG,
    required this.createdAt,
    this.durationS = 0,
    this.distanceM = 0,
    this.heightMm = 0,
    this.restS = 0,
    this.exerciseName,
  });

  final int? id;
  final int exerciseId;
  final DateTime occurredAt;

  /// How many times the load moved. Integer, always. Zero when the movement
  /// is timed or measured in distance.
  final int reps;

  /// Grams. Zero means bodyweight. For an assisted movement this is the
  /// help, and less of it is the harder set.
  final int weightG;
  final int durationS;
  final int distanceM;
  final int heightMm;

  /// Seconds rested after this set. Zero when it was not recorded.
  final int restS;
  final DateTime createdAt;

  /// Joined in when listing a day, so the pass can group without a second
  /// lookup. Null on a write.
  final String? exerciseName;

  int get volumeGramReps => weightG * reps;

  factory GymSet.fromMap(Map<String, Object?> m) => GymSet(
        id: m['id'] as int?,
        exerciseId: m['exercise_id']! as int,
        occurredAt:
            DateTime.fromMillisecondsSinceEpoch(m['occurred_at']! as int),
        reps: m['reps']! as int,
        weightG: m['weight_g']! as int,
        durationS: m['duration_s'] as int? ?? 0,
        distanceM: m['distance_m'] as int? ?? 0,
        heightMm: m['height_mm'] as int? ?? 0,
        restS: m['rest_s'] as int? ?? 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(m['created_at']! as int),
        exerciseName: m['exercise_name'] as String?,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'exercise_id': exerciseId,
        'occurred_at': occurredAt.millisecondsSinceEpoch,
        'reps': reps,
        'weight_g': weightG,
        'duration_s': durationS,
        'distance_m': distanceM,
        'height_mm': heightMm,
        'rest_s': restS,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  GymSet copyWith({int? id, int? restS}) => GymSet(
        id: id ?? this.id,
        exerciseId: exerciseId,
        occurredAt: occurredAt,
        reps: reps,
        weightG: weightG,
        createdAt: createdAt,
        durationS: durationS,
        distanceM: distanceM,
        heightMm: heightMm,
        restS: restS ?? this.restS,
        exerciseName: exerciseName,
      );

  @override
  bool operator ==(Object other) => other is GymSet && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Sets for one exercise on one day, in the order they were logged.
class ExerciseBlock {
  const ExerciseBlock({
    required this.exerciseId,
    required this.name,
    required this.sets,
    this.kind = ExerciseKind.weightReps,
    this.muscles = const [],
    this.secondary = const [],
  });

  final int exerciseId;
  final String name;
  final ExerciseKind kind;
  final List<Muscle> muscles;
  final List<Muscle> secondary;
  final List<GymSet> sets;
}
