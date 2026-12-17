import 'package:flutter_test/flutter_test.dart';
import 'package:shopping_list/apps/gym/data/effort.dart';
import 'package:shopping_list/apps/gym/data/gym_migrations.dart';
import 'package:shopping_list/apps/gym/data/gym_repository.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/core/db/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('a harder finish outranks the same reps done first', () {
    const early = [
      EffortSet(reps: 14, weightG: 60000),
      EffortSet(reps: 12, weightG: 60000),
      EffortSet(reps: 12, weightG: 60000),
    ];
    const late = [
      EffortSet(reps: 12, weightG: 60000),
      EffortSet(reps: 12, weightG: 60000),
      EffortSet(reps: 14, weightG: 60000),
    ];

    final a = Effort.score(ExerciseKind.weightReps, early);
    final b = Effort.score(ExerciseKind.weightReps, late);

    expect(a.raw, b.raw);
    expect(b.actual, greaterThan(a.actual));

    final verdict = Effort.compare(a, b);
    expect(verdict!.raw, EffortDirection.flat);
    expect(verdict.actual, EffortDirection.up);
    expect(verdict.line, 'Same work. Harder finish.');
  });

  test('less assistance scores higher', () {
    final helped = Effort.score(ExerciseKind.assisted, const [
      EffortSet(reps: 8, weightG: 40000),
    ]);
    final freer = Effort.score(ExerciseKind.assisted, const [
      EffortSet(reps: 8, weightG: 10000),
    ]);
    expect(freer.raw, greaterThan(helped.raw));
  });

  test('pull-ups are reps, planks are time, assistance is not kilograms',
      () async {
    sqfliteFfiInit();
    final database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      modules: [gymMigrations],
    );
    final repo = GymRepository(database);
    final all = await repo.exercises();
    expect(
      all.firstWhere((e) => e.name == 'Pull-up').kind,
      ExerciseKind.reps,
    );
    expect(
      all.firstWhere((e) => e.name == 'Plank').kind,
      ExerciseKind.duration,
    );
    expect(
      all.firstWhere((e) => e.name == 'Bench press').muscles,
      isNotEmpty,
    );

    final grabitor = await repo.addExercise('Grabitor');
    await repo.saveExercise(grabitor.copyWith(kind: ExerciseKind.assisted));
    final day = DateTime(2026, 8, 13);
    await repo.logSet(
      exerciseId: grabitor.id!,
      reps: 10,
      weightG: 30000,
      day: day,
    );
    final squat = all.firstWhere((e) => e.name == 'Squat');
    await repo.logSet(
      exerciseId: squat.id!,
      reps: 5,
      weightG: 80000,
      day: day,
    );

    expect(await repo.volumeOnDay(day), 80000 * 5);
    await database.close();
  });
}
