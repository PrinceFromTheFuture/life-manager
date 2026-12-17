import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/routine.dart';
import 'package:shopping_list/core/util/normalize.dart';

class RoutineDao {
  RoutineDao(this._db);

  final Database _db;

  Future<List<Routine>> all() async {
    final routines = await _db.query(
      'gym_routines',
      orderBy: 'sort ASC, id ASC',
    );
    if (routines.isEmpty) return const [];
    final moves = await _db.rawQuery(
      '''
      SELECT m.*, e.name AS exercise_name, e.kind AS exercise_kind
      FROM gym_routine_moves m
      JOIN gym_exercises e ON e.id = m.exercise_id
      ORDER BY m.sort ASC, m.id ASC
      ''',
    );
    final targets = await _db.query(
      'gym_routine_targets',
      orderBy: 'sort ASC, id ASC',
    );
    final targetsByMove = <int, List<RoutineTarget>>{};
    for (final row in targets) {
      targetsByMove
          .putIfAbsent(row['move_id']! as int, () => [])
          .add(RoutineTarget(
            reps: row['reps'] as int?,
            weightG: row['weight_g'] as int?,
            durationS: row['duration_s'] as int?,
            distanceM: row['distance_m'] as int?,
            heightMm: row['height_mm'] as int?,
          ));
    }
    final movesByRoutine = <int, List<RoutineMove>>{};
    for (final row in moves) {
      final id = row['id']! as int;
      movesByRoutine
          .putIfAbsent(row['routine_id']! as int, () => [])
          .add(RoutineMove(
            id: id,
            exerciseId: row['exercise_id']! as int,
            exerciseName: row['exercise_name']! as String,
            kind: ExerciseKind.parse(row['exercise_kind'] as String?),
            restS: row['rest_s']! as int,
            targets: targetsByMove[id] ?? const [],
          ));
    }
    return [
      for (final row in routines)
        Routine(
          id: row['id']! as int,
          name: row['name']! as String,
          sort: row['sort']! as int,
          moves: movesByRoutine[row['id']! as int] ?? const [],
        ),
    ];
  }

  Future<Routine> save(Routine routine) async {
    final name = cleanName(routine.name);
    return _db.transaction((txn) async {
      late final int routineId;
      if (routine.id == null) {
        final next = Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COALESCE(MAX(sort), -1) + 1 FROM gym_routines',
              ),
            ) ??
            0;
        routineId = await txn.insert('gym_routines', {
          'name': name,
          'sort': next,
        });
      } else {
        routineId = routine.id!;
        await txn.update(
          'gym_routines',
          {'name': name},
          where: 'id = ?',
          whereArgs: [routineId],
        );
        await txn.delete(
          'gym_routine_moves',
          where: 'routine_id = ?',
          whereArgs: [routineId],
        );
      }

      final savedMoves = <RoutineMove>[];
      for (var i = 0; i < routine.moves.length; i++) {
        final move = routine.moves[i];
        final moveId = await txn.insert('gym_routine_moves', {
          'routine_id': routineId,
          'exercise_id': move.exerciseId,
          'sort': i,
          'rest_s': move.restS,
        });
        final savedTargets = <RoutineTarget>[];
        for (var s = 0; s < move.targets.length; s++) {
          final target = move.targets[s];
          await txn.insert('gym_routine_targets', {
            'move_id': moveId,
            'sort': s,
            'reps': target.reps,
            'weight_g': target.weightG,
            'duration_s': target.durationS,
            'distance_m': target.distanceM,
            'height_mm': target.heightMm,
          });
          savedTargets.add(target);
        }
        savedMoves.add(RoutineMove(
          id: moveId,
          exerciseId: move.exerciseId,
          exerciseName: move.exerciseName,
          kind: move.kind,
          restS: move.restS,
          targets: savedTargets,
        ));
      }

      return Routine(
        id: routineId,
        name: name,
        sort: routine.sort,
        moves: savedMoves,
      );
    });
  }

  Future<void> delete(int id) =>
      _db.delete('gym_routines', where: 'id = ?', whereArgs: [id]);
}
