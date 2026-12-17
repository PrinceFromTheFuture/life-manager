import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/apps/gym/data/effort.dart';
import 'package:shopping_list/apps/gym/data/gym_activity.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/gym_set.dart';
import 'package:shopping_list/apps/gym/data/models/muscle.dart';
import 'package:shopping_list/apps/gym/data/models/progress.dart';

class SetDao {
  SetDao(this._db);

  final DatabaseExecutor _db;

  Future<List<GymSet>> onDay(DateTime day) async {
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    final rows = await _db.rawQuery(
      '''
      SELECT s.*, e.name AS exercise_name, e.kind AS exercise_kind,
             e.muscles AS exercise_muscles,
             e.muscles_secondary AS exercise_secondary
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.occurred_at >= ? AND s.occurred_at < ?
      ORDER BY s.created_at ASC, s.id ASC
      ''',
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    );
    return rows.map(GymSet.fromMap).toList();
  }

  Future<GymSet> insert(GymSet set) async {
    final id = await _db.insert('gym_sets', set.toMap());
    return set.copyWith(id: id);
  }

  Future<void> patchRest(int id, int restS) => _db.update(
        'gym_sets',
        {'rest_s': restS},
        where: 'id = ?',
        whereArgs: [id],
      );

  Future<void> delete(int id) =>
      _db.delete('gym_sets', where: 'id = ?', whereArgs: [id]);

  Future<GymSet?> byId(int id) async {
    final rows = await _db.rawQuery(
      '''
      SELECT s.*, e.name AS exercise_name
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.id = ?
      LIMIT 1
      ''',
      [id],
    );
    return rows.isEmpty ? null : GymSet.fromMap(rows.first);
  }

  Future<int> countOnDay(DateTime day) async {
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT COUNT(*) FROM gym_sets '
            'WHERE occurred_at >= ? AND occurred_at < ?',
            [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
          ),
        ) ??
        0;
  }

  Future<int> volumeOnDay(DateTime day) async {
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            '''
            SELECT COALESCE(SUM(CASE
              WHEN e.kind IS NULL OR e.kind = 'weight_reps'
              THEN s.weight_g * s.reps ELSE 0 END), 0)
            FROM gym_sets s
            JOIN gym_exercises e ON e.id = s.exercise_id
            WHERE s.occurred_at >= ? AND s.occurred_at < ?
            ''',
            [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
          ),
        ) ??
        0;
  }

  /// Distinct exercise names on a day, in the order they first appeared.
  Future<List<String>> exerciseNamesOnDay(DateTime day) async {
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    final rows = await _db.rawQuery(
      '''
      SELECT e.name
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.occurred_at >= ? AND s.occurred_at < ?
      GROUP BY e.id
      ORDER BY MIN(s.created_at) ASC
      ''',
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    );
    return [for (final row in rows) row['name']! as String];
  }

  Future<int> setsTodayFor(int exerciseId, DateTime day) async {
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    return Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT COUNT(*) FROM gym_sets '
            'WHERE exercise_id = ? AND occurred_at >= ? AND occurred_at < ?',
            [
              exerciseId,
              from.millisecondsSinceEpoch,
              to.millisecondsSinceEpoch,
            ],
          ),
        ) ??
        0;
  }

  Future<WeekSummary> weekSummary(DateTime weekStart) async {
    final from = GymActivity.startOfDay(weekStart);
    final to = from.add(const Duration(days: 7));
    final row = (await _db.rawQuery(
      '''
      SELECT
        COUNT(*) AS sets,
        COALESCE(SUM(CASE
          WHEN e.kind IS NULL OR e.kind = 'weight_reps'
          THEN s.weight_g * s.reps ELSE 0 END), 0) AS volume
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.occurred_at >= ? AND s.occurred_at < ?
      ''',
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    ))
        .first;

    // Distinct UTC days can split a local evening across two buckets.
    // Count local calendar days in Dart instead.
    final dayRows = await _db.query(
      'gym_sets',
      columns: ['occurred_at'],
      where: 'occurred_at >= ? AND occurred_at < ?',
      whereArgs: [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    );
    final days = <int>{};
    for (final r in dayRows) {
      days.add(GymActivity.dayKey(
        DateTime.fromMillisecondsSinceEpoch(r['occurred_at']! as int),
      ));
    }

    return WeekSummary(
      weekStart: weekStart,
      daysTrained: days.length,
      trainedDayKeys: days.toList()..sort(),
      sets: row['sets']! as int,
      volumeGramReps: (row['volume'] as num).toInt(),
    );
  }

  Future<List<Map<String, Object?>>> progressRows(DateTime weekStart) async {
    final from = GymActivity.startOfDay(weekStart);
    final to = from.add(const Duration(days: 7));
    return _db.rawQuery(
      '''
      SELECT
        e.id,
        e.name,
        e.on_rack,
        e.last_weight_g,
        e.last_reps,
        e.sort,
        (SELECT s.weight_g FROM gym_sets s
          WHERE s.exercise_id = e.id
          ORDER BY s.occurred_at DESC, s.id DESC LIMIT 1) AS last_set_weight,
        (SELECT s.reps FROM gym_sets s
          WHERE s.exercise_id = e.id
          ORDER BY s.occurred_at DESC, s.id DESC LIMIT 1) AS last_set_reps,
        (SELECT s.occurred_at FROM gym_sets s
          WHERE s.exercise_id = e.id
          ORDER BY s.occurred_at DESC, s.id DESC LIMIT 1) AS last_set_at,
        (SELECT MAX(s.weight_g) FROM gym_sets s
          WHERE s.exercise_id = e.id) AS best_weight,
        (SELECT MAX(s.reps) FROM gym_sets s
          WHERE s.exercise_id = e.id) AS best_reps,
        (SELECT COALESCE(SUM(CASE
            WHEN e.kind IS NULL OR e.kind = 'weight_reps'
            THEN s.weight_g * s.reps ELSE 0 END), 0) FROM gym_sets s
          WHERE s.exercise_id = e.id
            AND s.occurred_at >= ? AND s.occurred_at < ?) AS week_volume,
        (SELECT COUNT(*) FROM gym_sets s
          WHERE s.exercise_id = e.id
            AND s.occurred_at >= ? AND s.occurred_at < ?) AS week_sets
      FROM gym_exercises e
      WHERE EXISTS (SELECT 1 FROM gym_sets s WHERE s.exercise_id = e.id)
      ORDER BY e.sort ASC, e.name ASC
      ''',
      [
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
      ],
    );
  }

  /// Heaviest set per local calendar day for [exerciseId], oldest first.
  /// Grouped in Dart so an evening session is not split across UTC midnight.
  Future<List<WorkoutMark>> workoutMarks(int exerciseId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT s.occurred_at, s.weight_g, s.reps, s.duration_s, s.distance_m,
             s.height_mm, e.kind
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.exercise_id = ?
      ORDER BY s.occurred_at ASC, s.id ASC
      ''',
      [exerciseId],
    );
    return marksFromRows(rows);
  }

  /// Every exercise's workouts, oldest first.
  ///
  /// One pass over the table so the progress list does not issue a query
  /// per movement.
  Future<Map<int, List<WorkoutMark>>> workoutMarksByExercise() async {
    final rows = await _db.rawQuery(
      '''
      SELECT s.exercise_id, s.occurred_at, s.weight_g, s.reps, s.duration_s,
             s.distance_m, s.height_mm, e.kind
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      ORDER BY s.occurred_at ASC, s.id ASC
      ''',
    );

    final grouped = <int, List<Map<String, Object?>>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row['exercise_id']! as int, () => []).add(row);
    }

    return {
      for (final entry in grouped.entries)
        entry.key: marksFromRows(entry.value),
    };
  }

  /// Public so grouping can be tested without logging through the repository.
  static List<WorkoutMark> marksFromRows(List<Map<String, Object?>> rows) {
    final byDay = <int, _DayAcc>{};
    final order = <int>[];
    for (final row in rows) {
      final at =
          DateTime.fromMillisecondsSinceEpoch(row['occurred_at']! as int);
      final key = GymActivity.dayKey(at);
      final weight = row['weight_g']! as int;
      final reps = row['reps']! as int;
      final kind = ExerciseKind.parse(row['kind'] as String?);
      var acc = byDay[key];
      if (acc == null) {
        acc = _DayAcc(day: GymActivity.startOfDay(at), kind: kind);
        byDay[key] = acc;
        order.add(key);
      }
      acc.sets++;
      if (kind.countsTowardVolume) acc.volumeGramReps += weight * reps;
      if (weight > acc.topWeightG ||
          (weight == acc.topWeightG && reps > acc.topReps)) {
        acc.topWeightG = weight;
        acc.topReps = reps;
      }
      acc.efforts.add(EffortSet(
        reps: reps,
        weightG: weight,
        durationS: row['duration_s'] as int? ?? 0,
        distanceM: row['distance_m'] as int? ?? 0,
        heightMm: row['height_mm'] as int? ?? 0,
      ));
    }
    return [
      for (final key in order)
        WorkoutMark(
          day: byDay[key]!.day,
          topWeightG: byDay[key]!.topWeightG,
          topReps: byDay[key]!.topReps,
          sets: byDay[key]!.sets,
          volumeGramReps: byDay[key]!.volumeGramReps,
          kind: byDay[key]!.kind,
          rawScore: Effort.score(byDay[key]!.kind, byDay[key]!.efforts).raw,
          actualScore:
              Effort.score(byDay[key]!.kind, byDay[key]!.efforts).actual,
        ),
    ];
  }

  /// The previous calendar day this movement was trained, sets in log order.
  Future<List<GymSet>> previousSession(int exerciseId, DateTime beforeDay) async {
    final before = GymActivity.startOfDay(beforeDay).millisecondsSinceEpoch;
    final latest = await _db.rawQuery(
      '''
      SELECT occurred_at FROM gym_sets
      WHERE exercise_id = ? AND occurred_at < ?
      ORDER BY occurred_at DESC
      LIMIT 1
      ''',
      [exerciseId, before],
    );
    if (latest.isEmpty) return const [];
    final at = DateTime.fromMillisecondsSinceEpoch(
      latest.first['occurred_at']! as int,
    );
    final from = GymActivity.startOfDay(at);
    final to = GymActivity.startOfNextDay(at);
    final rows = await _db.query(
      'gym_sets',
      where: 'exercise_id = ? AND occurred_at >= ? AND occurred_at < ?',
      whereArgs: [
        exerciseId,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
      ],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(GymSet.fromMap).toList();
  }

  Future<int?> feeling(DateTime day) async {
    final rows = await _db.query(
      'gym_days',
      where: 'day_key = ?',
      whereArgs: [GymActivity.dayKey(day)],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['feeling'] as int?;
  }

  Future<void> setFeeling(DateTime day, int feeling) => _db.insert(
        'gym_days',
        {'day_key': GymActivity.dayKey(day), 'feeling': feeling},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<List<ExerciseBlock>> blocks(DateTime day) async {
    final sets = await onDay(day);
    final order = <int>[];
    final grouped = <int, List<GymSet>>{};
    final names = <int, String>{};
    final kinds = <int, ExerciseKind>{};
    final muscles = <int, List<Muscle>>{};
    final secondary = <int, List<Muscle>>{};
    final from = GymActivity.startOfDay(day);
    final to = GymActivity.startOfNextDay(day);
    final meta = await _db.rawQuery(
      '''
      SELECT s.exercise_id, e.kind, e.muscles, e.muscles_secondary, e.name
      FROM gym_sets s
      JOIN gym_exercises e ON e.id = s.exercise_id
      WHERE s.occurred_at >= ? AND s.occurred_at < ?
      ORDER BY s.created_at ASC, s.id ASC
      ''',
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    );
    for (final row in meta) {
      final id = row['exercise_id']! as int;
      kinds[id] = ExerciseKind.parse(row['kind'] as String?);
      muscles[id] = parseMuscles(row['muscles'] as String?);
      secondary[id] = parseMuscles(row['muscles_secondary'] as String?);
      names[id] = row['name']! as String;
    }
    for (final set in sets) {
      if (!grouped.containsKey(set.exerciseId)) {
        order.add(set.exerciseId);
        grouped[set.exerciseId] = [];
      }
      grouped[set.exerciseId]!.add(set);
    }
    return [
      for (final id in order)
        ExerciseBlock(
          exerciseId: id,
          name: names[id] ?? 'Exercise',
          kind: kinds[id] ?? ExerciseKind.weightReps,
          muscles: muscles[id] ?? const [],
          secondary: secondary[id] ?? const [],
          sets: grouped[id]!,
        ),
    ];
  }
}

class _DayAcc {
  _DayAcc({required this.day, required this.kind});

  final DateTime day;
  final ExerciseKind kind;
  int topWeightG = 0;
  int topReps = 0;
  int sets = 0;
  int volumeGramReps = 0;
  final List<EffortSet> efforts = [];
}
