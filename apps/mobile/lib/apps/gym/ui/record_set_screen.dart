import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:shopping_list/apps/gym/data/gym_activity.dart';
import 'package:shopping_list/apps/gym/data/models/exercise.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/exercises_screen.dart';
import 'package:shopping_list/apps/gym/ui/load_keypad.dart';
import 'package:shopping_list/apps/gym/ui/muscle_figure.dart';
import 'package:shopping_list/apps/gym/ui/stamp.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/util/load.dart';

/// Log a set. Built for the rest between sets: pick from the rack, confirm
/// the last load, stamp. The screen stays on that exercise so set 2, 3 and 4
/// are one tap each.
class RecordSetScreen extends ConsumerStatefulWidget {
  const RecordSetScreen({super.key, this.exerciseId, this.forDay});

  final int? exerciseId;

  /// When set, the set lands on this day. Otherwise today — not whichever
  /// pass you were looking at.
  final DateTime? forDay;

  static Future<void> open(
    BuildContext context, {
    int? exerciseId,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => RecordSetScreen(exerciseId: exerciseId),
      ),
    );
  }

  @override
  ConsumerState<RecordSetScreen> createState() => _RecordSetScreenState();
}

class _RecordSetScreenState extends ConsumerState<RecordSetScreen> {
  int? _exerciseId;
  late DateTime _day;
  LoadEntry _load = LoadEntry();
  RepsEntry _reps = RepsEntry();
  RepsEntry _extra = RepsEntry();
  KeypadField _field = KeypadField.weight;
  bool _onExtra = false;
  bool _logging = false;
  bool _didPrefill = false;

  @override
  void initState() {
    super.initState();
    _exerciseId = widget.exerciseId;
    _day = GymActivity.startOfDay(widget.forDay ?? DateTime.now());
  }

  void _apply(Exercise exercise) {
    _exerciseId = exercise.id;
    _didPrefill = true;
    _onExtra = false;
    final kind = exercise.kind;
    _load = (exercise.lastWeightG != null
            ? LoadEntry.fromGrams(exercise.lastWeightG!)
            : LoadEntry())
        .pendingReplace;
    final primary = switch (kind) {
      ExerciseKind.duration => exercise.lastDurationS ?? 30,
      ExerciseKind.distance => exercise.lastDistanceM ?? 1000,
      ExerciseKind.height => (exercise.lastHeightMm ?? 400) ~/ 10,
      _ => exercise.lastReps ?? 8,
    };
    _reps = RepsEntry.fromValue(primary).pendingReplace;
    final extra = switch (kind) {
      ExerciseKind.distance => exercise.lastDurationS ?? 0,
      ExerciseKind.height => exercise.lastReps ?? 1,
      _ => 0,
    };
    _extra = RepsEntry.fromValue(extra).pendingReplace;
    _field = kind.usesWeight ? KeypadField.weight : KeypadField.reps;
  }

  void _focus(KeypadField field, {bool extra = false}) {
    setState(() {
      _field = field;
      _onExtra = extra;
      if (field == KeypadField.weight) {
        _load = _load.pendingReplace;
      } else if (extra) {
        _extra = _extra.pendingReplace;
      } else {
        _reps = _reps.pendingReplace;
      }
    });
  }

  void _select(Exercise exercise) {
    setState(() => _apply(exercise));
  }

  bool _canLog(Exercise exercise) => switch (exercise.kind) {
        ExerciseKind.duration ||
        ExerciseKind.distance ||
        ExerciseKind.height =>
          _reps.value > 0,
        _ => _reps.value > 0,
      };

  Future<void> _log(Exercise exercise) async {
    if (_logging || !_canLog(exercise)) return;
    final kind = exercise.kind;
    final reps = switch (kind) {
      ExerciseKind.duration || ExerciseKind.distance => 0,
      ExerciseKind.height => _extra.value,
      _ => _reps.value,
    };
    final weightG = kind.usesWeight ? _load.grams : 0;
    final durationS = switch (kind) {
      ExerciseKind.duration => _reps.value,
      ExerciseKind.distance => _extra.value,
      _ => 0,
    };
    final distanceM = kind == ExerciseKind.distance ? _reps.value : 0;
    final heightMm = kind == ExerciseKind.height ? _reps.value * 10 : 0;

    setState(() => _logging = true);
    try {
      await ref.read(gymControllerProvider).logSet(
            exerciseId: exercise.id!,
            reps: reps,
            weightG: weightG,
            day: _day,
            durationS: durationS,
            distanceM: distanceM,
            heightMm: heightMm,
          );
      if (!mounted) return;
      await showSetStamp(
        context,
        exercise: exercise.name,
        weightG: weightG,
        reps: reps,
        line: MeasureFormat.performed(
          kind: kind,
          reps: kind == ExerciseKind.height ? _extra.value : reps,
          weightG: weightG,
          durationS: durationS,
          distanceM: distanceM,
          heightMm: heightMm,
        ),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      showPaperSnack(
        context,
        message: "That didn't save. Try again. ($e)",
      );
    } finally {
      if (mounted) {
        setState(() {
          _logging = false;
          _load = _load.pendingReplace;
          _reps = _reps.pendingReplace;
        });
      }
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: 'Which day?',
      useRootNavigator: false,
    );
    if (picked == null || !mounted) return;
    setState(() => _day = GymActivity.startOfDay(picked));
  }

  ExerciseKind _kindOfSelected() {
    final all = ref.read(exercisesProvider).valueOrNull ?? const <Exercise>[];
    for (final exercise in all) {
      if (exercise.id == _exerciseId) return exercise.kind;
    }
    return ExerciseKind.weightReps;
  }

  void _nudge(int direction) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_field == KeypadField.weight) {
        _load = _load.addGrams(direction * 2500);
      } else if (_onExtra) {
        _extra = _extra.add(direction);
      } else {
        final step = switch (_kindOfSelected()) {
          ExerciseKind.duration => 5,
          ExerciseKind.distance => 100,
          ExerciseKind.height => 5,
          _ => 1,
        };
        _reps = _reps.add(direction * step);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final rack = ref.watch(rackProvider);
    final all = ref.watch(exercisesProvider);

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(
        title: const Text('Record a set'),
      ),
      body: rack.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Text('$e', style: Type.caption.copyWith(color: palette.faded)),
        ),
        data: (exercises) {
          if (exercises.isEmpty && _exerciseId == null) {
            return const _EmptyRack();
          }

          final catalogue =
              all.maybeWhen(data: (list) => list, orElse: () => exercises);
          Exercise? selected;
          for (final e in catalogue) {
            if (e.id == _exerciseId) {
              selected = e;
              break;
            }
          }

          if (!_didPrefill && selected != null) {
            _apply(selected);
          }

          final logging = selected;

          return Column(
            children: [
              Expanded(
                child: logging == null
                    ? _RackPicker(exercises: exercises, onSelect: _select)
                    : _SetEditor(
                        exercise: logging,
                        day: _day,
                        load: _load,
                        reps: _reps,
                        field: _field,
                        onExtra: _onExtra,
                        extra: _extra,
                        onField: _focus,
                        onNudge: _nudge,
                        onPickDay: _pickDay,
                        onSwitch: () => setState(() {
                          _exerciseId = null;
                          _didPrefill = false;
                        }),
                      ),
              ),
              if (logging != null)
                SetKeypad(
                  field: _field,
                  load: _load,
                  reps: _onExtra ? _extra : _reps,
                  onLoad: (next) => setState(() => _load = next),
                  onReps: (next) => setState(() {
                    if (_onExtra) {
                      _extra = next;
                    } else {
                      _reps = next;
                    }
                  }),
                  onLog: _logging ? () {} : () => _log(logging),
                  canLog: !_logging && _canLog(logging),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _EmptyRack extends StatelessWidget {
  const _EmptyRack();

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nothing on the rack.',
            style: Type.display.copyWith(color: palette.print, fontSize: 26),
          ),
          const SizedBox(height: Space.md),
          Text(
            'Put exercises on it from the list, then come back to log.',
            style: Type.body.copyWith(color: palette.faded),
          ),
          const SizedBox(height: Space.xl),
          FilledButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ExercisesScreen()),
            ),
            child: const Text('Open exercises'),
          ),
        ],
      ),
    );
  }
}

class _RackPicker extends StatelessWidget {
  const _RackPicker({required this.exercises, required this.onSelect});

  final List<Exercise> exercises;
  final ValueChanged<Exercise> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return ListView(
      padding: const EdgeInsets.only(bottom: Space.xxl),
      children: [
        Padding(
          padding:
              const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.sm),
          child: Text(
            'ON THE RACK',
            style: Type.eyebrow.copyWith(color: palette.faded),
          ),
        ),
        const SizedBox(height: Space.sm),
        for (final exercise in exercises)
          _RackRow(
            exercise: exercise,
            onTap: () => onSelect(exercise),
          ),
      ],
    );
  }
}

class _RackRow extends StatelessWidget {
  const _RackRow({required this.exercise, required this.onTap});

  final Exercise exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final last = exercise.lastLine;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.sm),
      child: Material(
        color: HomePalette.tile,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md + 4,
            ),
            child: Row(
              children: [
                MuscleFigure(
                  primary: exercise.muscles,
                  secondary: exercise.secondary,
                  height: 64,
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Text(
                    exercise.name,
                    style: Type.itemLarge.copyWith(color: palette.print),
                  ),
                ),
                const SizedBox(width: Space.md),
                Text(
                  last,
                  style: Type.mono.copyWith(color: palette.faded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SetEditor extends ConsumerWidget {
  const _SetEditor({
    required this.exercise,
    required this.day,
    required this.load,
    required this.reps,
    required this.field,
    required this.onExtra,
    required this.extra,
    required this.onField,
    required this.onNudge,
    required this.onPickDay,
    required this.onSwitch,
  });

  final Exercise exercise;
  final DateTime day;
  final LoadEntry load;
  final RepsEntry reps;
  final KeypadField field;
  final bool onExtra;
  final RepsEntry extra;
  final void Function(KeypadField field, {bool extra}) onField;
  final ValueChanged<int> onNudge;
  final VoidCallback onPickDay;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final todayCount = ref.watch(setsTodayProvider((exercise.id!, day)));

    return ListView(
      padding:
          const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md),
      children: [
        InkWell(
          onTap: onSwitch,
          child: Row(
            children: [
              MuscleFigure(
                primary: exercise.muscles,
                secondary: exercise.secondary,
                height: 72,
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      exercise.name.toUpperCase(),
                      style: Type.eyebrow.copyWith(color: palette.carbon),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      exercise.kind == ExerciseKind.assisted
                          ? 'Assisted · less is harder'
                          : exercise.kind.label,
                      style: Type.caption.copyWith(color: palette.faded),
                    ),
                  ],
                ),
              ),
              Text(
                'Change',
                style: Type.caption.copyWith(color: palette.faded),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.sm),
        todayCount.maybeWhen(
          data: (n) => Text(
            n == 0
                ? 'First set'
                : 'Set ${n + 1}'
                    '${exercise.lastLine == 'No sets yet' ? '' : ' · last ${exercise.lastLine}'}',
            style: Type.caption.copyWith(color: palette.faded),
          ),
          orElse: () => const SizedBox.shrink(),
        ),
        const SizedBox(height: Space.md),
        InkWell(
          onTap: onPickDay,
          child: Row(
            children: [
              Text(
                _dayLabel(day),
                style: Type.item.copyWith(color: palette.print),
              ),
              const SizedBox(width: Space.sm),
              Text(
                'Change day',
                style: Type.caption.copyWith(color: palette.faded),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.xl),
        _Fields(
          kind: exercise.kind,
          load: load,
          reps: reps,
          extra: extra,
          field: field,
          onExtra: onExtra,
          onField: onField,
        ),
        const SizedBox(height: Space.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => onNudge(-1),
                child: Text(_nudgeLabel(exercise.kind, field, down: true)),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: OutlinedButton(
                onPressed: () => onNudge(1),
                child: Text(_nudgeLabel(exercise.kind, field, down: false)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _dayLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final difference = today.difference(date).inDays;
    if (difference == 0) return 'Today';
    if (difference == 1) return 'Yesterday';
    return DateFormat('EEE d MMM').format(date);
  }
}

String _nudgeLabel(ExerciseKind kind, KeypadField field, {required bool down}) {
  final sign = down ? '−' : '+';
  if (field == KeypadField.weight) return '$sign 2.5 kg';
  return switch (kind) {
    ExerciseKind.duration => '$sign 5s',
    ExerciseKind.distance => '$sign 100 m',
    ExerciseKind.height => '$sign 5 cm',
    _ => '$sign 1',
  };
}

class _Fields extends StatelessWidget {
  const _Fields({
    required this.kind,
    required this.load,
    required this.reps,
    required this.extra,
    required this.field,
    required this.onExtra,
    required this.onField,
  });

  final ExerciseKind kind;
  final LoadEntry load;
  final RepsEntry reps;
  final RepsEntry extra;
  final KeypadField field;
  final bool onExtra;
  final void Function(KeypadField field, {bool extra}) onField;

  @override
  Widget build(BuildContext context) {
    final primary = switch (kind) {
      ExerciseKind.duration => ('Time', reps.display, 's', false),
      ExerciseKind.distance => ('Distance', reps.display, 'm', false),
      ExerciseKind.height => ('Height', reps.display, 'cm', false),
      ExerciseKind.reps => ('Reps', reps.display, null, false),
      ExerciseKind.assisted => ('Reps', reps.display, null, false),
      ExerciseKind.weightReps => ('Reps', reps.display, null, false),
    };
    final secondary = switch (kind) {
      ExerciseKind.weightReps => (
          'Weight',
          load.display,
          Load.unit,
          true,
        ),
      ExerciseKind.assisted => (
          'Assist',
          load.display,
          Load.unit,
          true,
        ),
      ExerciseKind.distance => ('Time', extra.display, 's', false),
      ExerciseKind.height => ('Jumps', extra.display, null, false),
      _ => null,
    };

    return Row(
      children: [
        Expanded(
          child: _ValueField(
            label: primary.$1,
            value: primary.$2,
            unit: primary.$3,
            selected: field == KeypadField.reps && !onExtra,
            onTap: () => onField(KeypadField.reps),
          ),
        ),
        if (secondary != null) ...[
          const SizedBox(width: Space.md),
          Expanded(
            child: _ValueField(
              label: secondary.$1,
              value: secondary.$2,
              unit: secondary.$3,
              selected: secondary.$4
                  ? field == KeypadField.weight
                  : onExtra,
              onTap: () => onField(
                secondary.$4 ? KeypadField.weight : KeypadField.reps,
                extra: !secondary.$4,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ValueField extends StatelessWidget {
  const _ValueField({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Material(
      color: palette.paperShade,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding:
              const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.sm),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? palette.carbon : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label.toUpperCase(),
                style: Type.eyebrow.copyWith(
                  color: selected ? palette.carbon : palette.faded,
                ),
              ),
              const SizedBox(height: Space.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    value,
                    style: Type.totalDisplay.copyWith(
                      color: palette.print,
                      fontSize: 36,
                    ),
                  ),
                  if (unit != null) ...[
                    const SizedBox(width: Space.xs),
                    Text(
                      unit!,
                      style: Type.caption.copyWith(color: palette.faded),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
