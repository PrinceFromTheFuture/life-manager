import 'package:shopping_list/core/db/migration.dart';

/// Schema owned by the gym app.
///
/// New in this build, so there is nothing to adopt — no `adoptIfTableExists`.
const ModuleMigrations gymMigrations = ModuleMigrations(
  moduleId: 'gym',
  migrations: [
    Migration(
      version: 1,
      statements: [
        '''
        CREATE TABLE IF NOT EXISTS gym_exercises (
          id             INTEGER PRIMARY KEY AUTOINCREMENT,
          name           TEXT    NOT NULL UNIQUE,
          on_rack        INTEGER NOT NULL DEFAULT 1,
          last_weight_g  INTEGER,
          last_reps      INTEGER,
          sort           INTEGER NOT NULL DEFAULT 0
        )
        ''',
        '''
        CREATE TABLE IF NOT EXISTS gym_sets (
          id           INTEGER PRIMARY KEY AUTOINCREMENT,
          exercise_id  INTEGER NOT NULL
                               REFERENCES gym_exercises(id) ON DELETE CASCADE,
          occurred_at  INTEGER NOT NULL,
          reps         INTEGER NOT NULL,
          weight_g     INTEGER NOT NULL,
          created_at   INTEGER NOT NULL
        )
        ''',
        '''
        CREATE INDEX IF NOT EXISTS idx_gym_sets_day
          ON gym_sets(occurred_at DESC)
        ''',
        '''
        CREATE INDEX IF NOT EXISTS idx_gym_sets_exercise
          ON gym_sets(exercise_id, occurred_at DESC)
        ''',

        // A starter rack. `OR IGNORE` so renaming or deleting one of these
        // later is not undone by a reinstall of the same migration.
        '''
        INSERT OR IGNORE INTO gym_exercises (name, on_rack, sort) VALUES
          ('Squat', 1, 0),
          ('Bench press', 1, 1),
          ('Deadlift', 1, 2),
          ('Overhead press', 1, 3),
          ('Barbell row', 1, 4),
          ('Pull-up', 1, 5),
          ('Romanian deadlift', 0, 6),
          ('Lunge', 0, 7),
          ('Hip thrust', 0, 8),
          ('Plank', 0, 9)
        ''',
      ],
    ),

    // A movement is not always kilograms times reps. Assisted work gets
    // harder as the help comes off. Time, distance, and height are their
    // own numbers. Routines are the sessions you start on purpose.
    Migration(
      version: 2,
      statements: [
        '''
        ALTER TABLE gym_exercises ADD COLUMN kind TEXT NOT NULL DEFAULT 'weight_reps'
        ''',
        '''
        ALTER TABLE gym_exercises ADD COLUMN muscles TEXT NOT NULL DEFAULT ''
        ''',
        '''
        ALTER TABLE gym_exercises ADD COLUMN muscles_secondary TEXT NOT NULL DEFAULT ''
        ''',
        '''
        ALTER TABLE gym_exercises ADD COLUMN last_duration_s INTEGER
        ''',
        '''
        ALTER TABLE gym_exercises ADD COLUMN last_distance_m INTEGER
        ''',
        '''
        ALTER TABLE gym_exercises ADD COLUMN last_height_mm INTEGER
        ''',
        '''
        ALTER TABLE gym_sets ADD COLUMN duration_s INTEGER NOT NULL DEFAULT 0
        ''',
        '''
        ALTER TABLE gym_sets ADD COLUMN distance_m INTEGER NOT NULL DEFAULT 0
        ''',
        '''
        ALTER TABLE gym_sets ADD COLUMN height_mm INTEGER NOT NULL DEFAULT 0
        ''',
        '''
        ALTER TABLE gym_sets ADD COLUMN rest_s INTEGER NOT NULL DEFAULT 0
        ''',
        '''
        CREATE TABLE gym_routines (
          id   INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT    NOT NULL,
          sort INTEGER NOT NULL DEFAULT 0
        )
        ''',
        '''
        CREATE TABLE gym_routine_moves (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          routine_id  INTEGER NOT NULL
                              REFERENCES gym_routines(id) ON DELETE CASCADE,
          exercise_id INTEGER NOT NULL
                              REFERENCES gym_exercises(id) ON DELETE CASCADE,
          sort        INTEGER NOT NULL DEFAULT 0,
          rest_s      INTEGER NOT NULL DEFAULT 90
        )
        ''',
        '''
        CREATE TABLE gym_routine_targets (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          move_id     INTEGER NOT NULL
                              REFERENCES gym_routine_moves(id) ON DELETE CASCADE,
          sort        INTEGER NOT NULL DEFAULT 0,
          reps        INTEGER,
          weight_g    INTEGER,
          duration_s  INTEGER,
          distance_m  INTEGER,
          height_mm   INTEGER
        )
        ''',
        '''
        CREATE TABLE gym_days (
          day_key INTEGER PRIMARY KEY,
          feeling INTEGER
        )
        ''',
        '''
        UPDATE gym_exercises SET kind = 'reps', muscles = 'lats,biceps', muscles_secondary = 'back'
          WHERE name = 'Pull-up'
        ''',
        '''
        UPDATE gym_exercises SET kind = 'duration', muscles = 'abs', muscles_secondary = 'shoulders'
          WHERE name = 'Plank'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'quads,glutes', muscles_secondary = 'hamstrings'
          WHERE name = 'Squat'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'chest', muscles_secondary = 'shoulders,triceps'
          WHERE name = 'Bench press'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'back,hamstrings', muscles_secondary = 'glutes'
          WHERE name = 'Deadlift'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'shoulders', muscles_secondary = 'triceps'
          WHERE name = 'Overhead press'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'back', muscles_secondary = 'biceps'
          WHERE name = 'Barbell row'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'hamstrings', muscles_secondary = 'glutes,back'
          WHERE name = 'Romanian deadlift'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'quads,glutes', muscles_secondary = 'hamstrings'
          WHERE name = 'Lunge'
        ''',
        '''
        UPDATE gym_exercises SET muscles = 'glutes', muscles_secondary = 'hamstrings'
          WHERE name = 'Hip thrust'
        ''',
        '''
        UPDATE gym_exercises SET kind = 'assisted'
          WHERE lower(name) LIKE '%grabitor%'
             OR lower(name) LIKE '%gravitron%'
             OR lower(name) LIKE '%graviator%'
        ''',
      ],
    ),
  ],
);
