import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:shopping_list/apps/calendar/reminders/reminder_plan.dart';
import 'package:shopping_list/core/design/stamp_ink.dart';

/// A snooze tapped in the shade while the app is closed runs here, in a
/// background isolate the plugin starts.
@pragma('vm:entry-point')
void reminderBackgroundResponse(NotificationResponse response) {
  final payload = ReminderPayload.decode(response.payload);
  if (payload == null || response.actionId != ReminderService.snoozeAction) return;
  final service = ReminderService();
  unawaited(service.init().then((_) => service.snooze(payload)));
}

/// What the phone currently lets reminders do.
class ReminderAccess {
  const ReminderAccess({
    required this.notifications,
    required this.exact,
    required this.fullScreen,
  });

  static const ReminderAccess all = ReminderAccess(notifications: true, exact: true, fullScreen: true);

  /// Anything shows at all.
  final bool notifications;

  /// On the minute rather than whenever Android next batches its alarms.
  final bool exact;

  /// Lights the screen and opens the reminder over the lock screen.
  final bool fullScreen;

  bool get complete => notifications && exact && fullScreen;
}

/// The calendar's line to Android's notifications.
///
/// Every reminder is one notification that carries a full-screen intent:
/// with the phone in hand it drops down from the top, with the screen off or
/// locked Android lights it and opens the reminder screen instead.
///
/// Times are handed over as UTC instants: a reminder is a moment, not a wall
/// clock reading, so a timezone database is never needed and the background
/// isolate can snooze without one.
class ReminderService {
  ReminderService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  static const String snoozeAction = 'snooze';
  static const String dismissAction = 'dismiss';
  static const Duration snoozeFor = Duration(minutes: 10);

  static const String _channel = 'calendar_events';
  static const List<String> _retiredChannels = ['calendar_reminders', 'calendar_alarms'];
  static const String _icon = 'ic_stat_reminder';

  static const MethodChannel _activity = MethodChannel('spindle/android');

  /// Android only; tests and other hosts get a service that does nothing.
  static bool get supported => !kIsWeb && Platform.isAndroid;

  bool _ready = false;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  Future<void> init({void Function(NotificationResponse response)? onResponse}) async {
    if (!supported || _ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_icon),
      ),
      onDidReceiveNotificationResponse: onResponse,
      onDidReceiveBackgroundNotificationResponse: reminderBackgroundResponse,
    );
    final android = _android;
    for (final id in _retiredChannels) {
      await android?.deleteNotificationChannel(channelId: id);
    }
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channel,
        'Reminders',
        description: 'Before an event starts. Opens full screen when the phone is locked.',
        importance: Importance.max,
        enableVibration: true,
      ),
    );
    _ready = true;
  }

  /// The reminder that opened the app from cold, if one did.
  Future<ReminderPayload?> launchPayload() async {
    if (!supported) return null;
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    final response = details.notificationResponse;
    if (response?.actionId != null) return null;
    return ReminderPayload.decode(response?.payload);
  }

  /// Read only: nothing here prompts.
  Future<ReminderAccess> access() async {
    if (!supported) return ReminderAccess.all;
    final android = _android;
    if (android == null) return ReminderAccess.all;
    return ReminderAccess(
      notifications: await android.areNotificationsEnabled() ?? true,
      exact: await android.canScheduleExactNotifications() ?? true,
      fullScreen: await _ask('canUseFullScreenIntent') ?? true,
    );
  }

  /// The system prompt the first time; Android's notification settings once
  /// it has been refused, because then the prompt no longer appears.
  Future<void> allowNotifications() async {
    final android = _android;
    if (!supported || android == null) return;
    final granted = await android.requestNotificationsPermission() ?? true;
    if (!granted) await _ask('openNotificationSettings');
  }

  /// Opens Android's page for it; there is no prompt.
  Future<void> allowFullScreen() async {
    if (!supported) return;
    await _android?.requestFullScreenIntentPermission();
  }

  /// Opens Android's page for it; there is no prompt.
  Future<void> allowExact() async {
    if (!supported) return;
    await _android?.requestExactAlarmsPermission();
  }

  /// Make the system's pending reminders exactly [plan]. A snooze runs out
  /// unless its event is no longer among the [reminding] keys: deleted, or
  /// its reminders turned off.
  Future<void> sync(List<PlannedReminder> plan, {required Set<String> reminding}) async {
    if (!supported) return;
    await init();
    final wanted = {for (final item in plan) item.id: item};
    for (final pending in await _plugin.pendingNotificationRequests()) {
      final payload = ReminderPayload.decode(pending.payload);
      if (payload == null) continue;
      final stale = payload.snoozed ? !reminding.contains(payload.key) : !wanted.containsKey(pending.id);
      if (stale) await _plugin.cancel(id: pending.id);
    }
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    final now = DateTime.now();
    for (final item in plan) {
      if (!item.fireAt.isAfter(now)) continue;
      await _schedule(item.payload, item.fireAt, exact: exact);
    }
  }

  Future<void> snooze(ReminderPayload payload) async {
    if (!supported) return;
    await init();
    await _plugin.cancel(id: payload.id);
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    await _schedule(payload.asSnoozed(), DateTime.now().add(snoozeFor), exact: exact);
  }

  /// Clear it: the notification, and any snooze of the same event.
  Future<void> dismiss(ReminderPayload payload) async {
    if (!supported) return;
    await _plugin.cancel(id: payload.id);
    await _plugin.cancel(id: payload.asSnoozed().id);
  }

  /// The activity shows over the lock screen only while a reminder is up.
  Future<void> releaseLockScreen() => _ask('releaseLockScreen');

  Future<T?> _ask<T>(String method) async {
    if (!supported) return null;
    try {
      return await _activity.invokeMethod<T>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _schedule(ReminderPayload payload, DateTime at, {required bool exact}) {
    final ink = payload.inkId == null ? null : StampInk.byId(payload.inkId).dark;
    // Gone from the shade once the event is over; a snooze past the end
    // still gets a minute to be seen.
    final shown = payload.endsAt.difference(at);
    final details = AndroidNotificationDetails(
      _channel,
      'Reminders',
      icon: _icon,
      color: ink,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.reminder,
      fullScreenIntent: true,
      autoCancel: false,
      timeoutAfter: math.max(shown.inMilliseconds, const Duration(minutes: 1).inMilliseconds),
      visibility: NotificationVisibility.public,
      when: payload.startsAt.millisecondsSinceEpoch,
      usesChronometer: true,
      chronometerCountDown: true,
      actions: const [
        AndroidNotificationAction(snoozeAction, 'Snooze 10 min'),
        AndroidNotificationAction(dismissAction, 'Dismiss'),
      ],
    );
    return _plugin.zonedSchedule(
      id: payload.id,
      title: payload.title,
      body: payload.when,
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      notificationDetails: NotificationDetails(android: details),
      androidScheduleMode:
          exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload.encode(),
    );
  }
}

final reminderServiceProvider = Provider<ReminderService>((ref) => ReminderService());

/// Re-read whenever the settings page comes back into view.
final reminderAccessProvider = FutureProvider.autoDispose<ReminderAccess>(
  (ref) => ref.watch(reminderServiceProvider).access(),
);
