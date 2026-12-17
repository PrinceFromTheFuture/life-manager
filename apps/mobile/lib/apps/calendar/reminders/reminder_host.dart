import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/calendar/data/expand/days.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_plan.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_screen.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_service.dart';
import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/calendar/widget/upcoming_widget.dart';
import 'package:shopping_list/core/design/paper_snack.dart';

/// Keeps the phone's reminders, and its home-screen widget, in step with the
/// calendar, and answers the reminders.
///
/// Every calendar write, and every return to the app, hands the next three
/// weeks of reminders to the system and the coming week to the widget. A reminder that fires — or that opened
/// the app from cold — comes up as the full-screen [ReminderScreen].
class ReminderHost extends ConsumerStatefulWidget {
  const ReminderHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ReminderHost> createState() => _ReminderHostState();
}

class _ReminderHostState extends ConsumerState<ReminderHost> with WidgetsBindingObserver {
  Timer? _debounce;
  int? _showing;

  ReminderService get _service => ref.read(reminderServiceProvider);

  @override
  void initState() {
    super.initState();
    if (!ReminderService.supported) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  Future<void> _start() async {
    try {
      await _service.init(onResponse: _onResponse);
      final launch = await _service.launchPayload();
      if (launch != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _open(launch));
      }
    } on Object catch (error) {
      debugPrint('Reminders unavailable: $error');
      return;
    }
    _schedule();
  }

  void _onResponse(NotificationResponse response) {
    final payload = ReminderPayload.decode(response.payload);
    if (payload == null) return;
    switch (response.actionId) {
      case ReminderService.snoozeAction:
        unawaited(_service.snooze(payload));
      case ReminderService.dismissAction:
        unawaited(_service.dismiss(payload));
      default:
        _open(payload);
    }
  }

  void _open(ReminderPayload payload) {
    if (_showing == payload.id) return;
    final navigator = paperSnackNavigatorKey.currentState;
    if (navigator == null) return;
    _showing = payload.id;
    unawaited(
      navigator.push(ReminderScreen.route(payload)).whenComplete(() {
        if (_showing == payload.id) _showing = null;
      }),
    );
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), () => unawaited(_sync()));
  }

  Future<void> _sync() async {
    try {
      final repo = ref.read(calendarRepositoryProvider);
      final now = DateTime.now();
      final tickets = await repo.ticketsOn(
        from: Days.startOfDay(now),
        to: now.add(ReminderPlan.horizon),
      );
      final places = <int, Place>{
        for (final place in await repo.places())
          if (place.id != null) place.id!: place,
      };
      try {
        await UpcomingWidget.publish(tickets, places: places, now: now);
      } on Object catch (error) {
        debugPrint('Home widget update failed: $error');
      }
      await _service.sync(
        ReminderPlan.build(tickets, places: places, now: now),
        reminding: {for (final ticket in tickets) if (ticket.reminder.isOn) ticket.key},
      );
    } on Object catch (error) {
      debugPrint('Reminder sync failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ReminderService.supported) {
      ref.listen<int>(calendarTickProvider, (_, __) => _schedule());
    }
    return widget.child;
  }
}
