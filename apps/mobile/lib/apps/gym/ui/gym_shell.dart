import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/day_pass_screen.dart';
import 'package:shopping_list/apps/gym/ui/exercises_screen.dart';
import 'package:shopping_list/apps/gym/ui/progress_screen.dart';
import 'package:shopping_list/apps/gym/ui/workouts_screen.dart';
import 'package:shopping_list/apps/receipts/ui/nav/divider_tabs.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/night_plate.dart';

/// Sets is the day. Workouts is where a session is built.
class GymShell extends ConsumerWidget {
  const GymShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final tab = ref.watch(gymTabProvider);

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
      body: Column(
        children: [
          DividerTabs(
            labels: const ['Sets', 'Workouts'],
            index: tab,
            onSelected: (i) => ref.read(gymTabProvider.notifier).state = i,
          ),
          Expanded(
            child: IndexedStack(
              index: tab,
              children: const [
                DayPassScreen(embedded: true),
                WorkoutsScreen(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
