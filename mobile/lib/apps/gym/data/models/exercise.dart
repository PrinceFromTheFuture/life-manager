import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/muscle.dart';

/// One movement you train.
///
/// Seeded with a starter rack and editable — a fixed enum would mean a
/// migration every time the programme changes. [kind] decides which numbers
/// the recorder asks for, and which direction counts as better.
class Exercise {
  const Exercise({
    this.id,
    required this.name,
    this.onRack = true,
    this.kind = ExerciseKind.weightReps,
    this.muscles = const [],
    this.secondary = const [],
    this.lastWeightG,
    this.lastReps,
    this.lastDurationS,
    this.lastDistanceM,
    this.lastHeightMm,
    this.sort = 0,
  });

  final int? id;
  final String name;

  /// Whether it appears in the fast picker. The rack is the short list you
  /// work from between sets; everything else stays in the catalogue.
  final bool onRack;

  final ExerciseKind kind;
  final List<Muscle> muscles;
  final List<Muscle> secondary;

  /// Last logged load, so the recorder can prefill. Grams, never a double.
  final int? lastWeightG;
  final int? lastReps;
  final int? lastDurationS;
  final int? lastDistanceM;
  final int? lastHeightMm;
  final int sort;

  factory Exercise.fromMap(Map<String, Object?> m) => Exercise(
        id: m['id'] as int?,
        name: m['name']! as String,
        onRack: (m['on_rack'] as int? ?? 1) == 1,
        kind: ExerciseKind.parse(m['kind'] as String?),
        muscles: parseMuscles(m['muscles'] as String?),
        secondary: parseMuscles(m['muscles_secondary'] as String?),
        lastWeightG: m['last_weight_g'] as int?,
        lastReps: m['last_reps'] as int?,
        lastDurationS: m['last_duration_s'] as int?,
        lastDistanceM: m['last_distance_m'] as int?,
        lastHeightMm: m['last_height_mm'] as int?,
        sort: m['sort']! as int,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'on_rack': onRack ? 1 : 0,
        'kind': kind.code,
        'muscles': writeMuscles(muscles),
        'muscles_secondary': writeMuscles(secondary),
        'last_weight_g': lastWeightG,
        'last_reps': lastReps,
        'last_duration_s': lastDurationS,
        'last_distance_m': lastDistanceM,
        'last_height_mm': lastHeightMm,
        'sort': sort,
      };

  Exercise copyWith({
    int? id,
    String? name,
    bool? onRack,
    ExerciseKind? kind,
    List<Muscle>? muscles,
    List<Muscle>? secondary,
    int? lastWeightG,
    int? lastReps,
    int? lastDurationS,
    int? lastDistanceM,
    int? lastHeightMm,
    int? sort,
  }) =>
      Exercise(
        id: id ?? this.id,
        name: name ?? this.name,
        onRack: onRack ?? this.onRack,
        kind: kind ?? this.kind,
        muscles: muscles ?? this.muscles,
        secondary: secondary ?? this.secondary,
        lastWeightG: lastWeightG ?? this.lastWeightG,
        lastReps: lastReps ?? this.lastReps,
        lastDurationS: lastDurationS ?? this.lastDurationS,
        lastDistanceM: lastDistanceM ?? this.lastDistanceM,
        lastHeightMm: lastHeightMm ?? this.lastHeightMm,
        sort: sort ?? this.sort,
      );

  String get lastLine {
    if (lastReps == null &&
        lastWeightG == null &&
        lastDurationS == null &&
        lastDistanceM == null &&
        lastHeightMm == null) {
      return 'No sets yet';
    }
    return MeasureFormat.performed(
      kind: kind,
      reps: lastReps ?? 0,
      weightG: lastWeightG ?? 0,
      durationS: lastDurationS ?? 0,
      distanceM: lastDistanceM ?? 0,
      heightMm: lastHeightMm ?? 0,
    );
  }

  @override
  bool operator ==(Object other) => other is Exercise && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
