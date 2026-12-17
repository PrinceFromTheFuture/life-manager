import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:intl/intl.dart';

import 'package:shopping_list/apps/gym/data/effort.dart';
import 'package:shopping_list/apps/gym/data/gym_activity.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/gym_set.dart';
import 'package:shopping_list/apps/gym/data/models/routine.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/live_workout_screen.dart';
import 'package:shopping_list/apps/gym/ui/muscle_figure.dart';
import 'package:shopping_list/apps/gym/ui/exercises_screen.dart';
import 'package:shopping_list/apps/gym/ui/progress_screen.dart';
import 'package:shopping_list/apps/gym/ui/record_set_screen.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/multi_view_drawer.dart';
import 'package:shopping_list/core/design/widgets/night_plate.dart';
import 'package:shopping_list/core/util/load.dart';

/// Today's day pass — the session is the calendar day.
///
/// The pass is blank until the first set is stamped onto it. Stepping the
/// date looks at earlier passes. Recording a set lands on today unless you
/// pick another day on the stamp itself.
class DayPassScreen extends ConsumerStatefulWidget {
  const DayPassScreen({super.key, this.day, this.embedded = false});

  /// When opened from the hub feed, the pass for that day. Otherwise today.
  final DateTime? day;

  /// Inside the gym shell the shell already owns the bar and the tabs.
  final bool embedded;

  @override
  ConsumerState<DayPassScreen> createState() => _DayPassScreenState();
}

class _DayPassScreenState extends ConsumerState<DayPassScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.day == null) return;
    final target = GymActivity.startOfDay(widget.day!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(selectedDayProvider.notifier).state = target;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final blocks = ref.watch(dayBlocksProvider);

    final page = Column(
      children: [
        const _DaySelector(),
        Expanded(
          child: blocks.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(Space.lg),
                child: Text(
                  '$e',
                  style: Type.caption.copyWith(color: palette.faded),
                ),
              ),
            ),
            data: (items) =>
                items.isEmpty ? const _BlankPass() : _PassBody(blocks: items),
          ),
        ),
        const _PassActions(),
      ],
    );

    if (widget.embedded) return page;

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(
        title: const Text('Gym'),
        actions: [
          NightPlate(
            icon: SolarIcons.GraphUp,
            label: 'Progress',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProgressScreen()),
            ),
          ),
          const SizedBox(width: Space.sm),
          NightPlate(
            icon: SolarIcons.Tuning,
            label: 'Exercises',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ExercisesScreen()),
            ),
          ),
          const SizedBox(width: Space.sm),
        ],
      ),
      body: page,
    );
  }
}

class _DaySelector extends ConsumerWidget {
  const _DaySelector();

  Future<void> _jump(BuildContext context, WidgetRef ref, DateTime day) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: 'Which day?',
      useRootNavigator: false,
    );
    if (picked == null) return;
    ref.read(selectedDayProvider.notifier).state =
        GymActivity.startOfDay(picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final day = ref.watch(selectedDayProvider);
    final volume = ref.watch(dayVolumeProvider);
    final blocks = ref.watch(dayBlocksProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isToday = day == today;

    final feeling = ref.watch(dayFeelingProvider).valueOrNull;

    final setCount = blocks.maybeWhen(
      data: (items) => items.fold<int>(0, (n, b) => n + b.sets.length),
      orElse: () => 0,
    );
    final setWord = setCount == 1 ? 'set' : 'sets';

    return Padding(
      padding:
          const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.md),
      child: Column(
        children: [
          Row(
            children: [
              NightPlate(
                icon: SolarIcons.AltArrowLeft,
                label: 'Previous day',
                size: 36,
                onTap: () => ref.read(selectedDayProvider.notifier).state =
                    day.subtract(const Duration(days: 1)),
              ),
              Expanded(
                child: InkWell(
                  onTap: () => _jump(context, ref, day),
                  child: Column(
                    children: [
                      Text(
                        _dayLabel(day).toUpperCase(),
                        style: Type.eyebrow.copyWith(color: palette.faded),
                      ),
                      const SizedBox(height: Space.xs),
                      Text(
                        '$setCount $setWord',
                        style: Type.totalDisplay.copyWith(
                          color: palette.print,
                          fontSize: 32,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        volume.maybeWhen(
                          data: Load.formatVolume,
                          orElse: () => '—',
                        ),
                        style: Type.caption.copyWith(color: palette.faded),
                      ),
                      if (feeling != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          _feelingWord(feeling),
                          style: Type.caption.copyWith(color: palette.carbon),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              NightPlate(
                icon: SolarIcons.AltArrowRight,
                label: 'Next day',
                size: 36,
                onTap: isToday
                    ? null
                    : () => ref.read(selectedDayProvider.notifier).state =
                        day.add(const Duration(days: 1)),
              ),
            ],
          ),
          // Always on the switcher, not inside the date picker — paging back
          // one day at a time is how you look around, not how you come home.
          if (!isToday)
            TextButton(
              onPressed: () => ref.read(selectedDayProvider.notifier).state =
                  GymActivity.startOfDay(DateTime.now()),
              child: const Text('Return to today'),
            ),
        ],
      ),
    );
  }

  static String _dayLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final difference = today.difference(date).inDays;
    if (difference == 0) return 'Today';
    if (difference == 1) return 'Yesterday';
    if (difference < 7) return DateFormat('EEEE d MMM').format(date);
    return DateFormat('EEE d MMM yyyy').format(date);
  }
}

const _feelingWords = ['Easy', 'Solid', 'Hard', 'Heavy', 'Spent'];

String _feelingWord(int feeling) {
  final index = feeling - 1;
  if (index < 0 || index >= _feelingWords.length) return '';
  return _feelingWords[index];
}

class _PassActions extends ConsumerWidget {
  const _PassActions();

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    final routines = await ref.read(routinesProvider.future);
    if (!context.mounted) return;
    if (routines.isEmpty) {
      ref.read(gymTabProvider.notifier).state = 1;
      return;
    }
    final picked = await showMultiViewDrawer<Routine>(
      context: context,
      initial: 'pick',
      views: {
        'pick': DrawerView(
          builder: (_) => _WorkoutPicker(routines: routines),
        ),
      },
    );
    if (picked == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveWorkoutScreen(routine: picked),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    return Container(
      color: palette.paper,
      padding: EdgeInsets.fromLTRB(
        Space.lg,
        Space.md,
        Space.lg,
        Space.md + MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => _start(context, ref),
              child: const Text('Workout'),
            ),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: () => RecordSetScreen.open(context),
              icon: const SolarIcon(
                SolarIcons.AddCircle,
                weight: SolarIconWeight.linear,
                color: HomePalette.ink,
                size: 18,
              ),
              label: const Text('Record a set'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkoutPicker extends StatelessWidget {
  const _WorkoutPicker({required this.routines});

  final List<Routine> routines;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const DrawerViewHeader(title: 'Start'),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
            children: [
              for (final routine in routines)
                _PickerRow(
                  routine: routine,
                  onTap: () => MultiViewDrawer.of(context).close(routine),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({required this.routine, required this.onTap});

  final Routine routine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final moves = routine.moves.length;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.md),
        child: Row(
          children: [
            Expanded(
              child: Text(
                routine.name,
                style: Type.item.copyWith(color: palette.print),
              ),
            ),
            Text(
              '$moves ${moves == 1 ? 'exercise' : 'exercises'}',
              style: Type.caption.copyWith(color: palette.faded),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlankPass extends StatelessWidget {
  const _BlankPass();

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
            'Blank pass.',
            style: Type.display.copyWith(color: palette.print, fontSize: 26),
          ),
          const SizedBox(height: Space.md),
          Text(
            'Record the first set. The day holds it.',
            style: Type.body.copyWith(color: palette.faded),
          ),
        ],
      ),
    );
  }
}

class _PassBody extends ConsumerWidget {
  const _PassBody({required this.blocks});

  final List<ExerciseBlock> blocks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.only(bottom: Space.xxl),
      children: [
        for (final block in blocks) ...[
          const SizedBox(height: Space.lg),
          _ExerciseBlock(
            block: block,
            onRecord: () => RecordSetScreen.open(
              context,
              exerciseId: block.exerciseId,
            ),
          ),
        ],
      ],
    );
  }
}

class _ExerciseBlock extends ConsumerWidget {
  const _ExerciseBlock({required this.block, required this.onRecord});

  final ExerciseBlock block;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final day = ref.watch(selectedDayProvider);
    final prior = ref.watch(priorSessionProvider((block.exerciseId, day)));
    final nowScore = Effort.score(block.kind, [
      for (final set in block.sets) _effortOf(set),
    ]);
    final before = prior.maybeWhen(
      data: (sets) => sets.isEmpty
          ? null
          : Effort.score(block.kind, [for (final set in sets) _effortOf(set)]),
      orElse: () => null,
    );
    final verdict = before == null ? null : Effort.compare(before, nowScore);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          child: InkWell(
            onTap: onRecord,
            child: Row(
              children: [
                MuscleFigure(
                  primary: block.muscles,
                  secondary: block.secondary,
                  height: 56,
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        block.name.toUpperCase(),
                        style: Type.eyebrow.copyWith(color: palette.faded),
                      ),
                      if (verdict != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          verdict.line,
                          style: Type.caption.copyWith(color: palette.carbon),
                        ),
                      ],
                    ],
                  ),
                ),
                Text(
                  '${block.sets.length}',
                  style: Type.mono.copyWith(color: palette.faded),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.sm),
        for (var i = 0; i < block.sets.length; i++)
          _SetRow(set: block.sets[i], index: i + 1, kind: block.kind),
      ],
    );
  }
}

EffortSet _effortOf(GymSet set) => EffortSet(
      reps: set.reps,
      weightG: set.weightG,
      durationS: set.durationS,
      distanceM: set.distanceM,
      heightMm: set.heightMm,
    );

class _SetRow extends ConsumerWidget {
  const _SetRow({
    required this.set,
    required this.index,
    required this.kind,
  });

  final GymSet set;
  final int index;
  final ExerciseKind kind;

  String _line() => MeasureFormat.performed(
        kind: kind,
        reps: set.reps,
        weightG: set.weightG,
        durationS: set.durationS,
        distanceM: set.distanceM,
        heightMm: set.heightMm,
      );

  /// A stamped set is a record of work. Swiping it away between sets is easy
  /// to do by accident, and there is no undo once the row is gone — so this
  /// asks first, same as deleting an expense or a standing order.
  Future<bool> _confirmDelete(BuildContext context) async {
    final palette = context.thermal;
    return await showDialog<bool>(
          context: context,
          useRootNavigator: false,
          builder: (context) => AlertDialog(
            backgroundColor: palette.paper,
            surfaceTintColor: Colors.transparent,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(18)),
            ),
            titleTextStyle:
                Type.display.copyWith(fontSize: 20, color: palette.print),
            contentTextStyle: Type.body.copyWith(color: palette.print),
            title: const Text('Delete this set?'),
            content: Text(
              '${_line()} is deleted for good.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Keep'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.sm),
      child: Dismissible(
        key: ValueKey('set-${set.id}'),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) => _confirmDelete(context),
        onDismissed: (_) => ref.read(gymControllerProvider).deleteSet(set.id!),
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: Space.lg),
          decoration: BoxDecoration(
            color: HomePalette.tile,
            borderRadius: BorderRadius.circular(18),
          ),
          child: const SolarIcon(
            SolarIcons.TrashBinMinimalistic,
            weight: SolarIconWeight.linear,
            color: HomePalette.mist,
            size: 20,
          ),
        ),
        child: Material(
          color: HomePalette.tile,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.carbon.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$index',
                    style: Type.mono.copyWith(color: palette.carbon),
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Text(
                    _line(),
                    style: Type.item.copyWith(color: palette.print),
                  ),
                ),
                if (set.restS > 0)
                  Text(
                    MeasureFormat.clock(set.restS),
                    style: Type.caption.copyWith(color: palette.faded),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
