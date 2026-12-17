import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';

import 'package:shopping_list/apps/gym/data/models/exercise.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/routine.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/muscle_figure.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/multi_view_drawer.dart';
import 'package:shopping_list/core/util/load.dart';

/// Put exercises in order, give each one its sets and the rest between them.
class WorkoutBuilderScreen extends ConsumerStatefulWidget {
  const WorkoutBuilderScreen({super.key, this.routine});

  final Routine? routine;

  static Future<void> open(BuildContext context, {Routine? routine}) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkoutBuilderScreen(routine: routine),
      ),
    );
  }

  @override
  ConsumerState<WorkoutBuilderScreen> createState() =>
      _WorkoutBuilderScreenState();
}

class _Draft {
  _Draft({required this.exercise, required this.restS, required this.targets});

  final Exercise exercise;
  int restS;
  final List<RoutineTarget> targets;
}

class _WorkoutBuilderScreenState extends ConsumerState<WorkoutBuilderScreen> {
  late final TextEditingController _name;
  late final List<_Draft> _moves;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.routine?.name ?? '');
    _moves = [
      for (final move in widget.routine?.moves ?? const <RoutineMove>[])
        _Draft(
          exercise: Exercise(
            id: move.exerciseId,
            name: move.exerciseName,
            kind: move.kind,
          ),
          restS: move.restS,
          targets: [...move.targets],
        ),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final all = await ref.read(exercisesProvider.future);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _moves.length; i++) {
          for (final exercise in all) {
            if (exercise.id == _moves[i].exercise.id) {
              _moves[i] = _Draft(
                exercise: exercise,
                restS: _moves[i].restS,
                targets: _moves[i].targets,
              );
            }
          }
        }
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Routine get _preview => Routine(
        name: _name.text.trim().isEmpty ? 'Workout' : _name.text.trim(),
        moves: [
          for (final move in _moves)
            RoutineMove(
              exerciseId: move.exercise.id!,
              exerciseName: move.exercise.name,
              kind: move.exercise.kind,
              restS: move.restS,
              targets: move.targets,
            ),
        ],
      );

  Future<void> _addExercise() async {
    final exercises = await ref.read(exercisesProvider.future);
    if (!mounted) return;
    final picked = await showMultiViewDrawer<Exercise>(
      context: context,
      initial: 'pick',
      views: {
        'pick': DrawerView(
          builder: (_) => _ExercisePicker(exercises: exercises),
        ),
      },
    );
    if (picked == null) return;
    setState(() {
      _moves.add(_Draft(
        exercise: picked,
        restS: picked.kind == ExerciseKind.duration ? 45 : 90,
        targets: [
          for (var i = 0; i < _openingSets(picked.kind); i++) _blank(picked),
        ],
      ));
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _moves.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(gymControllerProvider).saveRoutine(
            Routine(
              id: widget.routine?.id,
              name: name,
              sort: widget.routine?.sort ?? 0,
              moves: _preview.moves,
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showPaperSnack(context, message: "That didn't save. Try again. ($e)");
    }
  }

  Future<void> _delete() async {
    final id = widget.routine?.id;
    if (id == null) return;
    await ref.read(gymControllerProvider).deleteRoutine(id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final ready = _name.text.trim().isNotEmpty && _moves.isNotEmpty && !_saving;

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(
        title: Text(widget.routine == null ? 'New workout' : 'Edit workout'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.xxl),
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            style: Type.display.copyWith(fontSize: 28, color: palette.print),
            cursorColor: palette.carbon,
            decoration: InputDecoration(
              hintText: 'Push, legs, …',
              hintStyle: Type.display.copyWith(fontSize: 28, color: palette.faded),
              filled: false,
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Space.xs),
          Text(
            _moves.isEmpty
                ? 'Add the first exercise.'
                : '${_moves.length} ${_moves.length == 1 ? 'exercise' : 'exercises'} · ${MeasureFormat.length(_preview.estimatedSeconds)}',
            style: Type.caption.copyWith(color: palette.faded),
          ),
          const SizedBox(height: Space.lg),
          for (var i = 0; i < _moves.length; i++) ...[
            _MoveCard(
              draft: _moves[i],
              onChanged: () => setState(() {}),
              onRemove: () => setState(() => _moves.removeAt(i)),
            ),
            const SizedBox(height: Space.sm),
          ],
          OutlinedButton(
            onPressed: _addExercise,
            child: const Text('Add exercise'),
          ),
          const SizedBox(height: Space.lg),
          FilledButton(
            onPressed: ready ? _save : null,
            child: Text(_saving ? 'Saving…' : 'Save workout'),
          ),
          if (widget.routine != null)
            TextButton(
              onPressed: _delete,
              child: const Text('Delete workout'),
            ),
        ],
      ),
    );
  }
}

int _openingSets(ExerciseKind kind) => switch (kind) {
      ExerciseKind.duration || ExerciseKind.distance => 1,
      _ => 3,
    };

RoutineTarget _blank(Exercise exercise) => switch (exercise.kind) {
      ExerciseKind.weightReps => RoutineTarget(
          reps: exercise.lastReps ?? 8,
          weightG: exercise.lastWeightG ?? 0,
        ),
      ExerciseKind.reps => RoutineTarget(reps: exercise.lastReps ?? 8),
      ExerciseKind.assisted => RoutineTarget(
          reps: exercise.lastReps ?? 8,
          weightG: exercise.lastWeightG ?? 0,
        ),
      ExerciseKind.duration =>
        RoutineTarget(durationS: exercise.lastDurationS ?? 30),
      ExerciseKind.distance => RoutineTarget(
          distanceM: exercise.lastDistanceM ?? 1000,
          durationS: exercise.lastDurationS ?? 0,
        ),
      ExerciseKind.height => RoutineTarget(
          heightMm: exercise.lastHeightMm ?? 400,
          reps: exercise.lastReps ?? 1,
        ),
    };

class _MoveCard extends StatelessWidget {
  const _MoveCard({
    required this.draft,
    required this.onChanged,
    required this.onRemove,
  });

  final _Draft draft;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final kind = draft.exercise.kind;

    return Material(
      color: HomePalette.tile,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                MuscleFigure(
                  primary: draft.exercise.muscles,
                  secondary: draft.exercise.secondary,
                  height: 64,
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        draft.exercise.name,
                        style: Type.item.copyWith(color: palette.print),
                      ),
                      Text(
                        kind.label,
                        style: Type.caption.copyWith(color: palette.faded),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  onPressed: onRemove,
                  icon: const SolarIcon(
                    SolarIcons.TrashBinMinimalistic,
                    weight: SolarIconWeight.linear,
                    color: HomePalette.mist,
                    size: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            Row(
              children: [
                Text('Rest', style: Type.caption.copyWith(color: palette.faded)),
                const Spacer(),
                _Step(
                  label: '−15',
                  onTap: () {
                    draft.restS = (draft.restS - 15).clamp(0, 300);
                    onChanged();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  child: Text(
                    MeasureFormat.clock(draft.restS),
                    style: Type.mono.copyWith(color: palette.print),
                  ),
                ),
                _Step(
                  label: '+15',
                  onTap: () {
                    draft.restS = (draft.restS + 15).clamp(0, 300);
                    onChanged();
                  },
                ),
              ],
            ),
            for (var i = 0; i < draft.targets.length; i++)
              _TargetRow(
                index: i + 1,
                kind: kind,
                target: draft.targets[i],
                onReplace: (next) {
                  draft.targets[i] = next;
                  onChanged();
                },
                onRemove: draft.targets.length == 1
                    ? null
                    : () {
                        draft.targets.removeAt(i);
                        onChanged();
                      },
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  draft.targets.add(
                    draft.targets.isEmpty ? _blank(draft.exercise) : draft.targets.last,
                  );
                  onChanged();
                },
                child: const Text('Add set'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return TextButton(
      onPressed: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      style: TextButton.styleFrom(
        foregroundColor: palette.print,
        minimumSize: const Size(44, 32),
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      ),
      child: Text(label),
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({
    required this.index,
    required this.kind,
    required this.target,
    required this.onReplace,
    required this.onRemove,
  });

  final int index;
  final ExerciseKind kind;
  final RoutineTarget target;
  final ValueChanged<RoutineTarget> onReplace;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$index',
              style: Type.mono.copyWith(color: palette.carbon),
            ),
          ),
          Expanded(child: _editors(context)),
          if (onRemove != null)
            IconButton(
              tooltip: 'Remove set',
              onPressed: onRemove,
              icon: const SolarIcon(
                SolarIcons.CloseCircle,
                weight: SolarIconWeight.linear,
                color: HomePalette.mist,
                size: 18,
              ),
            ),
        ],
      ),
    );
  }

  Widget _editors(BuildContext context) {
    return switch (kind) {
      ExerciseKind.weightReps || ExerciseKind.assisted => Row(
          children: [
            _Num(
              value: Load.formatBare(target.weightG ?? 0),
              unit: kind == ExerciseKind.assisted ? 'assist' : 'kg',
              onSubmit: (text) {
                final grams = Load.tryParse(text);
                if (grams == null) return;
                onReplace(RoutineTarget(
                  reps: target.reps,
                  weightG: grams,
                  durationS: target.durationS,
                  distanceM: target.distanceM,
                  heightMm: target.heightMm,
                ));
              },
            ),
            const SizedBox(width: Space.sm),
            _Num(
              value: '${target.reps ?? 0}',
              unit: 'reps',
              onSubmit: (text) => onReplace(RoutineTarget(
                reps: int.tryParse(text) ?? target.reps,
                weightG: target.weightG,
              )),
            ),
          ],
        ),
      ExerciseKind.reps => _Num(
          value: '${target.reps ?? 0}',
          unit: 'reps',
          onSubmit: (text) =>
              onReplace(RoutineTarget(reps: int.tryParse(text) ?? target.reps)),
        ),
      ExerciseKind.duration => _Num(
          value: '${target.durationS ?? 0}',
          unit: 'sec',
          onSubmit: (text) => onReplace(
            RoutineTarget(durationS: int.tryParse(text) ?? target.durationS),
          ),
        ),
      ExerciseKind.distance => Row(
          children: [
            _Num(
              value: '${target.distanceM ?? 0}',
              unit: 'm',
              onSubmit: (text) => onReplace(RoutineTarget(
                distanceM: int.tryParse(text) ?? target.distanceM,
                durationS: target.durationS,
              )),
            ),
            const SizedBox(width: Space.sm),
            _Num(
              value: '${target.durationS ?? 0}',
              unit: 'sec',
              onSubmit: (text) => onReplace(RoutineTarget(
                distanceM: target.distanceM,
                durationS: int.tryParse(text) ?? target.durationS,
              )),
            ),
          ],
        ),
      ExerciseKind.height => Row(
          children: [
            _Num(
              value: '${(target.heightMm ?? 0) ~/ 10}',
              unit: 'cm',
              onSubmit: (text) {
                final cm = int.tryParse(text);
                if (cm == null) return;
                onReplace(RoutineTarget(heightMm: cm * 10, reps: target.reps));
              },
            ),
            const SizedBox(width: Space.sm),
            _Num(
              value: '${target.reps ?? 1}',
              unit: 'jumps',
              onSubmit: (text) => onReplace(RoutineTarget(
                heightMm: target.heightMm,
                reps: int.tryParse(text) ?? target.reps,
              )),
            ),
          ],
        ),
    };
  }
}

class _Num extends StatelessWidget {
  const _Num({
    required this.value,
    required this.unit,
    required this.onSubmit,
  });

  final String value;
  final String unit;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Expanded(
      child: TextFormField(
        key: ValueKey('$unit-$value'),
        initialValue: value,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: Type.mono.copyWith(color: palette.print),
        cursorColor: palette.carbon,
        decoration: InputDecoration(
          isDense: true,
          suffixText: unit,
          suffixStyle: Type.caption.copyWith(color: palette.faded),
        ),
        onChanged: onSubmit,
      ),
    );
  }
}

class _ExercisePicker extends StatelessWidget {
  const _ExercisePicker({required this.exercises});

  final List<Exercise> exercises;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const DrawerViewHeader(title: 'Exercise'),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
            children: [
              for (final exercise in exercises)
                InkWell(
                  onTap: () => MultiViewDrawer.of(context).close(exercise),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.sm),
                    child: Row(
                      children: [
                        MuscleFigure(
                          primary: exercise.muscles,
                          secondary: exercise.secondary,
                          height: 48,
                        ),
                        const SizedBox(width: Space.md),
                        Expanded(
                          child: Text(
                            exercise.name,
                            style: Type.item.copyWith(color: palette.print),
                          ),
                        ),
                        Text(
                          exercise.kind.label,
                          style: Type.caption.copyWith(color: palette.faded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
