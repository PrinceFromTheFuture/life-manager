import 'dart:convert';

import 'package:shopping_list/apps/calendar/data/clock.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';

/// Everything a reminder needs once it fires, carried inside the
/// notification itself: the full-screen reminder and a snooze from the shade both run
/// without opening the database.
class ReminderPayload {
  const ReminderPayload({
    required this.key,
    required this.title,
    required this.startsAt,
    required this.durationMinutes,
    required this.lead,
    this.inkId,
    this.iconId,
    this.placeId,
    this.placeTitle,
    this.snoozed = false,
  });

  static const String _app = 'calendar.reminder';

  /// The ticket's key, so the same event always lands on the same id.
  final String key;
  final String title;
  final DateTime startsAt;
  final int durationMinutes;

  /// Minutes before [startsAt] it was due.
  final int lead;
  final String? inkId;
  final String? iconId;
  final int? placeId;
  final String? placeTitle;
  final bool snoozed;

  DateTime get endsAt => startsAt.add(Duration(minutes: durationMinutes));

  /// One per lead of the event; a snooze has its own, so a fresh plan never
  /// clears it.
  int get id => ReminderPlan.idFor(snoozed ? 'snooze:$key:$lead' : '$key:$lead');

  ReminderPayload asSnoozed() => ReminderPayload(
        key: key,
        title: title,
        startsAt: startsAt,
        durationMinutes: durationMinutes,
        lead: lead,
        inkId: inkId,
        iconId: iconId,
        placeId: placeId,
        placeTitle: placeTitle,
        snoozed: true,
      );

  /// "14:30–15:30 · Home".
  String get when => [
        Clock.span(startsAt, durationMinutes),
        if (placeTitle != null) placeTitle!,
      ].join(' · ');

  String encode() => jsonEncode({
        'app': _app,
        'key': key,
        't': title,
        's': startsAt.millisecondsSinceEpoch,
        'd': durationMinutes,
        'l': lead,
        if (inkId != null) 'ink': inkId,
        if (iconId != null) 'icon': iconId,
        if (placeId != null) 'pid': placeId,
        if (placeTitle != null) 'place': placeTitle,
        if (snoozed) 'z': true,
      });

  /// Null for anything that is not a calendar reminder.
  static ReminderPayload? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map || m['app'] != _app) return null;
      return ReminderPayload(
        key: m['key'] as String,
        title: m['t'] as String,
        startsAt: DateTime.fromMillisecondsSinceEpoch(m['s'] as int),
        durationMinutes: m['d'] as int,
        lead: m['l'] as int? ?? 0,
        inkId: m['ink'] as String?,
        iconId: m['icon'] as String?,
        placeId: m['pid'] as int?,
        placeTitle: m['place'] as String?,
        snoozed: m['z'] == true,
      );
    } on Object {
      return null;
    }
  }
}

/// One reminder to hand to the system.
class PlannedReminder {
  const PlannedReminder({required this.fireAt, required this.payload});

  final DateTime fireAt;
  final ReminderPayload payload;

  int get id => payload.id;
}

/// Which reminders should be waiting with the system right now.
abstract final class ReminderPlan {
  /// How far ahead reminders are handed over. Opening the app, or any edit,
  /// rolls the window forward.
  static const Duration horizon = Duration(days: 21);

  /// Android keeps a few hundred alarms per app; the nearest of these are
  /// plenty for three weeks.
  static const int limit = 64;

  static List<PlannedReminder> build(
    Iterable<Ticket> tickets, {
    required Map<int, Place> places,
    required DateTime now,
  }) {
    final out = <PlannedReminder>[];
    for (final ticket in tickets) {
      final place = ticket.locationId == null ? null : places[ticket.locationId!];
      for (final lead in ticket.reminder.leads) {
        final fireAt = ticket.startsAt.subtract(Duration(minutes: lead));
        if (!fireAt.isAfter(now)) continue;
        out.add(
          PlannedReminder(
            fireAt: fireAt,
            payload: ReminderPayload(
              key: ticket.key,
              title: ticket.title,
              startsAt: ticket.startsAt,
              durationMinutes: ticket.durationMinutes,
              lead: lead,
              inkId: ticket.inkId ?? place?.inkId,
              iconId: ticket.iconId ?? place?.iconId,
              placeId: place?.id,
              placeTitle: place?.title,
            ),
          ),
        );
      }
    }
    out.sort((a, b) => a.fireAt.compareTo(b.fireAt));
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// FNV-1a folded to a positive 31-bit int: Android notification ids are
  /// Java ints, and the same key must map to the same id on every run.
  static int idFor(String key) {
    var hash = 0x811c9dc5;
    for (final unit in utf8.encode(key)) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }
}
