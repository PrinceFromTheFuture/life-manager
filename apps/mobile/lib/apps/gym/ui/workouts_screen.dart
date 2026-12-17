import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';

import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/routine.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/live_workout_screen.dart';
import 'package:shopping_list/apps/gym/ui/workout_builder_screen.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';

/// Saved sessions. Tap one to change it. Play starts it.
class WorkoutsScreen extends ConsumerWidget {
  const WorkoutsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final routines = ref.watch(routinesProvider);

    return Column(
      children: [
        Expanded(
          child: routines.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Text('$e', style: Type.caption.copyWith(color: palette.faded)),
            ),
            data: (items) => items.isEmpty
                ? const _Empty()
                : ListView(
                    padding: const EdgeInsets.fromLTRB(
                      Space.lg,
                      Space.lg,
                      Space.lg,
                      Space.md,
                    ),
                    children: [
                      for (final routine in items) ...[
                        _RoutineCard(routine: routine),
                        const SizedBox(height: Space.sm),
                      ],
                    ],
                  ),
          ),
        ),
        Container(
          color: palette.paper,
          padding: EdgeInsets.fromLTRB(
            Space.lg,
            Space.md,
            Space.lg,
            Space.md + MediaQuery.paddingOf(context).bottom,
          ),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => WorkoutBuilderScreen.open(context),
              child: const Text('New workout'),
            ),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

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
            'No workouts yet.',
            style: Type.display.copyWith(color: palette.print, fontSize: 26),
          ),
          const SizedBox(height: Space.md),
          Text(
            'Build the session, then start it from Sets.',
            style: Type.body.copyWith(color: palette.faded),
          ),
        ],
      ),
    );
  }
}

class _RoutineCard extends StatelessWidget {
  const _RoutineCard({required this.routine});

  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final moves = routine.moves.length;
    final moveWord = moves == 1 ? 'exercise' : 'exercises';

    return Material(
      color: HomePalette.tile,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => WorkoutBuilderScreen.open(context, routine: routine),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      routine.name,
                      style: Type.item.copyWith(color: palette.print),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$moves $moveWord · ${MeasureFormat.length(routine.estimatedSeconds)}',
                      style: Type.caption.copyWith(color: palette.faded),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Start ${routine.name}',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => LiveWorkoutScreen(routine: routine),
                  ),
                ),
                icon: SolarIcon(
                  SolarIcons.PlayCircle,
                  weight: SolarIconWeight.linear,
                  color: palette.print,
                  size: 22,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
