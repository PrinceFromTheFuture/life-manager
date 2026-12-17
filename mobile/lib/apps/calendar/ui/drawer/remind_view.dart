import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/calendar/data/models/reminder.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_service.dart';
import 'package:shopping_list/apps/calendar/ui/drawer/drawer_parts.dart';
import 'package:shopping_list/apps/calendar/ui/drawer/event_session.dart';
import 'package:shopping_list/apps/calendar/ui/grid/grid_metrics.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/app_icon.dart';
import 'package:shopping_list/core/design/widgets/multi_view_drawer.dart';
import 'package:shopping_list/hub/account_screen.dart';

/// How long before: any of the leads, together.
///
/// Nothing here asks Android for anything; when the phone would hold a
/// reminder back, a line says what and leads to Settings, where it is fixed.
class RemindView extends ConsumerWidget {
  const RemindView({super.key, required this.session});

  final EventSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(reminderAccessProvider).valueOrNull ?? ReminderAccess.all;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final current = session.reminder;
        final missing = current.isOn ? _missing(access) : null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DrawerViewHeader(title: 'Remind me'),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DrawerGroup(
                      children: [
                        _Lead(
                          label: 'None',
                          selected: !current.isOn,
                          onTap: () => session.update((d) => d.reminder = Reminder.none),
                        ),
                        for (final lead in Reminder.options)
                          _Lead(
                            label: Reminder.describeLead(lead),
                            selected: current.has(lead),
                            onTap: () => session.update((d) => d.reminder = d.reminder.toggle(lead)),
                          ),
                      ],
                    ),
                    AnimatedSize(
                      duration: GridMetrics.drawerHeight,
                      alignment: Alignment.topCenter,
                      child: missing == null
                          ? const SizedBox(width: double.infinity)
                          : _Blocked(
                              message: missing,
                              onOpen: () {
                                ref.invalidate(reminderAccessProvider);
                                Navigator.of(context, rootNavigator: true).push(
                                  MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
            DrawerFooter(
              children: [
                DrawerPrimaryButton(
                  label: 'Done',
                  onTap: MultiViewDrawer.of(context).pop,
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  static String? _missing(ReminderAccess access) {
    if (!access.notifications) return 'Notifications are off for Spindle, so this reminder will not show.';
    if (!access.fullScreen) return 'This reminder will not open full screen while the phone is locked.';
    if (!access.exact) return 'This reminder may arrive a few minutes late.';
    return null;
  }
}

class _Blocked extends StatelessWidget {
  const _Blocked({required this.message, required this.onOpen});

  final String message;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.md),
      child: Material(
        color: Night.well,
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.md + 2, Space.md, Space.md, Space.md),
            child: Row(
              children: [
                const AppIcon(SolarIcons.BellOff, size: 20, color: Night.caution),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(message, style: Type.caption.copyWith(color: Night.bone)),
                      const SizedBox(height: 2),
                      Text('Allow it in Settings', style: Type.caption.copyWith(color: Night.caution)),
                    ],
                  ),
                ),
                const AppIcon(SolarIcons.AltArrowRight, size: 18, color: Night.mist),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Lead extends StatelessWidget {
  const _Lead({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            height: 50,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.md + 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: Type.item.copyWith(color: selected ? Night.bone : Night.mist),
                    ),
                  ),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 150),
                    opacity: selected ? 1 : 0,
                    child: const AppIcon(SolarIcons.CheckCircle, size: 20, color: Night.bone),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The routine and every time of it. Reached from the routine, from any of
/// its times, and from their edit forms.
class DeleteRoutineView extends StatefulWidget {
  const DeleteRoutineView({super.key, required this.session, this.onDone});

  final EventSession session;
  final void Function(BuildContext context)? onDone;

  @override
  State<DeleteRoutineView> createState() => _DeleteRoutineViewState();
}

class _DeleteRoutineViewState extends State<DeleteRoutineView> {
  bool _busy = false;

  Future<void> _delete() async {
    final drawer = MultiViewDrawer.of(context);
    unawaited(HapticFeedback.heavyImpact());
    setState(() => _busy = true);
    await widget.session.deleteRoutine();
    if (!mounted) return;
    final onDone = widget.onDone;
    if (onDone != null) {
      onDone(context);
    } else {
      drawer.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final series = session.series!;
    final drawer = MultiViewDrawer.of(context);
    final fromOccurrence = session.isOccurrence;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const DrawerViewHeader(title: 'Delete routine'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          child: Container(
            padding: const EdgeInsets.all(Space.lg),
            decoration: const BoxDecoration(
              color: Night.well,
              borderRadius: BorderRadius.all(Radius.circular(18)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppIcon(SolarIcons.Repeat, size: 24, color: Night.danger),
                const SizedBox(width: Space.md + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(series.title, style: Type.itemLarge.copyWith(color: Night.bone)),
                      const SizedBox(height: 2),
                      Text(
                        session.repeat.describe(),
                        style: Type.caption.copyWith(color: Night.mist),
                      ),
                      const SizedBox(height: Space.md),
                      Text(
                        'Every time goes, past and future, including any you changed. '
                        'This cannot be undone.',
                        style: Type.caption.copyWith(color: Night.bone),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        DrawerFooter(
          children: [
            if (fromOccurrence)
              DrawerSecondaryButton(
                label: 'Skip this time',
                onTap: () async {
                  drawer.close();
                  await session.remove();
                },
              )
            else
              DrawerSecondaryButton(label: 'Keep it', onTap: drawer.pop),
            DrawerPrimaryButton(
              label: 'Delete routine',
              color: Night.danger,
              busy: _busy,
              onTap: _delete,
            ),
          ],
        ),
      ],
    );
  }
}
