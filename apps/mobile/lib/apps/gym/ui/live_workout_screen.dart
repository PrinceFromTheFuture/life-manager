import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/gym/data/gym_activity.dart';
import 'package:shopping_list/apps/gym/data/models/exercise.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/routine.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/muscle_figure.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/util/load.dart';

/// One session, top to bottom. Checking a set starts the rest.
///
/// The clock, the running kilograms, and the rest bar are the three things
/// a session screen has to hold. Everything else stays on the movement.
class LiveWorkoutScreen extends ConsumerStatefulWidget {
  const LiveWorkoutScreen({super.key, required this.routine});

  final Routine routine;

  @override
  ConsumerState<LiveWorkoutScreen> createState() => _LiveWorkoutScreenState();
}

class _LiveWorkoutScreenState extends ConsumerState<LiveWorkoutScreen> {
  late final DateTime _started;
  Duration _banked = Duration.zero;
  DateTime? _runningFrom;
  Timer? _tick;
  bool _paused = false;

  late final List<List<RoutineTarget>> _targets;
  late final List<int> _done;
  int? _lastSetId;
  DateTime? _restFrom;
  DateTime? _restUntil;
  bool _askFeeling = false;

  @override
  void initState() {
    super.initState();
    _started = DateTime.now();
    _runningFrom = _started;
    _targets = [
      for (final move in widget.routine.moves) [...move.targets],
    ];
    _done = List.filled(widget.routine.moves.length, 0);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(_catchRest);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Duration get _elapsed {
    final extra = _runningFrom == null
        ? Duration.zero
        : DateTime.now().difference(_runningFrom!);
    return _banked + extra;
  }

  int? get _restLeft {
    final until = _restUntil;
    if (until == null) return null;
    final left = until.difference(DateTime.now()).inSeconds;
    return left < 0 ? 0 : left;
  }

  void _catchRest() {
    final left = _restLeft;
    if (left != null && left == 0) {
      unawaited(_closeRest(full: true));
    }
  }

  void _togglePause() {
    setState(() {
      if (_paused) {
        _runningFrom = DateTime.now();
        _paused = false;
      } else {
        if (_runningFrom != null) {
          _banked += DateTime.now().difference(_runningFrom!);
        }
        _runningFrom = null;
        _paused = true;
      }
    });
  }

  Future<void> _closeRest({required bool full}) async {
    final from = _restFrom;
    final id = _lastSetId;
    final until = _restUntil;
    _restFrom = null;
    _restUntil = null;
    _lastSetId = null;
    if (mounted) setState(() {});
    if (from != null && id != null) {
      final taken = full && until != null
          ? until.difference(from).inSeconds
          : DateTime.now().difference(from).inSeconds;
      if (taken > 0) {
        await ref.read(gymControllerProvider).patchRest(id, taken);
      }
    }
    if (full && mounted) unawaited(HapticFeedback.heavyImpact());
  }

  Future<void> _check(int moveIndex) async {
    final move = widget.routine.moves[moveIndex];
    final index = _done[moveIndex];
    if (index >= _targets[moveIndex].length) return;
    final target = _targets[moveIndex][index];
    if (_restUntil != null) await _closeRest(full: false);

    try {
      final saved = await ref.read(gymControllerProvider).logSet(
            exerciseId: move.exerciseId,
            reps: target.reps ?? 0,
            weightG: target.weightG ?? 0,
            durationS: target.durationS ?? 0,
            distanceM: target.distanceM ?? 0,
            heightMm: target.heightMm ?? 0,
          );
      if (!mounted) return;
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _done[moveIndex] = index + 1;
        _lastSetId = saved.id;
        if (move.restS > 0) {
          _restFrom = DateTime.now();
          _restUntil = _restFrom!.add(Duration(seconds: move.restS));
        }
      });
    } on Exception catch (e) {
      if (!mounted) return;
      showPaperSnack(context, message: "That set didn't save. ($e)");
    }
  }

  Future<void> _feel(int feeling) async {
    await ref.read(gymControllerProvider).setFeeling(
          GymActivity.startOfDay(DateTime.now()),
          feeling,
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final volume = ref.watch(dayVolumeProvider).valueOrNull;
    final exercises = ref.watch(exercisesProvider).valueOrNull ?? const [];

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(
        title: GestureDetector(
          onTap: _togglePause,
          child: Text(
            _paused ? 'Paused' : MeasureFormat.clock(_elapsed.inSeconds),
            style: Type.monoBold.copyWith(color: palette.print),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => setState(() => _askFeeling = true),
            child: const Text('Finish'),
          ),
        ],
      ),
      body: _askFeeling
          ? _Feeling(onPick: _feel)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0),
                  child: Row(
                    children: [
                      Text(
                        widget.routine.name.toUpperCase(),
                        style: Type.eyebrow.copyWith(color: palette.faded),
                      ),
                      const Spacer(),
                      Text(
                        volume == null ? '' : Load.formatVolume(volume),
                        style: Type.mono.copyWith(color: palette.print),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      Space.lg,
                      Space.md,
                      Space.lg,
                      Space.lg,
                    ),
                    children: [
                      for (var i = 0; i < widget.routine.moves.length; i++)
                        _LiveMove(
                          move: widget.routine.moves[i],
                          exercise: _find(exercises, widget.routine.moves[i].exerciseId),
                          targets: _targets[i],
                          done: _done[i],
                          onCheck: () => _check(i),
                        ),
                    ],
                  ),
                ),
                if (_restLeft != null) _RestBar(
                  left: _restLeft!,
                  onLess: () => setState(() {
                    _restUntil = _restUntil?.subtract(const Duration(seconds: 15));
                  }),
                  onMore: () => setState(() {
                    _restUntil = _restUntil?.add(const Duration(seconds: 15));
                  }),
                  onSkip: () => unawaited(_closeRest(full: false)),
                ),
              ],
            ),
    );
  }

  Exercise? _find(List<Exercise> exercises, int id) {
    for (final exercise in exercises) {
      if (exercise.id == id) return exercise;
    }
    return null;
  }
}

class _LiveMove extends StatelessWidget {
  const _LiveMove({
    required this.move,
    required this.exercise,
    required this.targets,
    required this.done,
    required this.onCheck,
  });

  final RoutineMove move;
  final Exercise? exercise;
  final List<RoutineTarget> targets;
  final int done;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Material(
        color: HomePalette.tile,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MuscleFigure(
                    primary: exercise?.muscles ?? const [],
                    secondary: exercise?.secondary ?? const [],
                    height: 56,
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          move.exerciseName,
                          style: Type.item.copyWith(color: palette.print),
                        ),
                        Text(
                          'Rest ${MeasureFormat.clock(move.restS)}',
                          style: Type.caption.copyWith(color: palette.faded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.sm),
              for (var i = 0; i < targets.length; i++)
                _SetCheck(
                  index: i + 1,
                  label: targets[i].line(move.kind),
                  done: i < done,
                  next: i == done,
                  onCheck: i == done ? onCheck : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetCheck extends StatelessWidget {
  const _SetCheck({
    required this.index,
    required this.label,
    required this.done,
    required this.next,
    required this.onCheck,
  });

  final int index;
  final String label;
  final bool done;
  final bool next;
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return InkWell(
      onTap: onCheck,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done ? palette.carbon : Colors.transparent,
                border: Border.all(
                  color: next || done ? palette.carbon : palette.faded,
                ),
              ),
              child: Text(
                '$index',
                style: Type.mono.copyWith(
                  color: done ? palette.paper : palette.print,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                label,
                style: Type.item.copyWith(
                  color: done ? palette.faded : palette.print,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RestBar extends StatelessWidget {
  const _RestBar({
    required this.left,
    required this.onLess,
    required this.onMore,
    required this.onSkip,
  });

  final int left;
  final VoidCallback onLess;
  final VoidCallback onMore;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Container(
      color: palette.paper,
      padding: EdgeInsets.fromLTRB(
        Space.lg,
        Space.sm,
        Space.lg,
        Space.md + MediaQuery.paddingOf(context).bottom,
      ),
      child: Material(
        color: HomePalette.tile,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs),
          child: Row(
            children: [
              TextButton(onPressed: onLess, child: const Text('−15')),
              Expanded(
                child: Text(
                  MeasureFormat.clock(left),
                  textAlign: TextAlign.center,
                  style: Type.totalDisplay.copyWith(
                    color: palette.print,
                    fontSize: 28,
                  ),
                ),
              ),
              TextButton(onPressed: onMore, child: const Text('+15')),
              TextButton(onPressed: onSkip, child: const Text('Skip')),
            ],
          ),
        ),
      ),
    );
  }
}

class _Feeling extends StatelessWidget {
  const _Feeling({required this.onPick});

  final ValueChanged<int> onPick;

  static const _words = ['Easy', 'Solid', 'Hard', 'Heavy', 'Spent'];

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.xxl),
      children: [
        Text(
          'How did it feel?',
          style: Type.display.copyWith(color: palette.print, fontSize: 28),
        ),
        const SizedBox(height: Space.lg),
        for (var i = 0; i < _words.length; i++) ...[
          Material(
            color: HomePalette.tile,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onPick(i + 1),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.lg,
                  vertical: Space.md + 4,
                ),
                child: Text(
                  _words[i],
                  style: Type.item.copyWith(color: palette.print),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
        ],
      ],
    );
  }
}
