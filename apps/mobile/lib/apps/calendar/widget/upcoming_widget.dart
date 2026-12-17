import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/data/upcoming.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';

/// Hands the phone's home-screen widget what is next.
///
/// The widget draws, drops what has ended and moves its own day labels on
/// with the clock; this only runs when the calendar changes or the app comes
/// back, so it sends more rows than the widget can show.
abstract final class UpcomingWidget {
  static const MethodChannel _channel = MethodChannel('spindle/android');

  static const int capacity = 16;

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static List<Map<String, Object?>> rows(
    Iterable<Ticket> tickets, {
    required Map<int, Place> places,
    required DateTime now,
  }) {
    final until = now.add(Upcoming.horizon);
    final coming = Upcoming.after(
      now,
      tickets.where((ticket) => ticket.startsAt.isBefore(until)),
      limit: capacity,
    );
    return [
      for (final ticket in coming)
        {
          'title': ticket.title,
          'start': ticket.startsAt.millisecondsSinceEpoch,
          'end': ticket.endsAt.millisecondsSinceEpoch,
          'ink': Night.inkOf(ticket, places[ticket.locationId]).toARGB32(),
          'place': places[ticket.locationId]?.title,
        },
    ];
  }

  static Future<void> publish(
    Iterable<Ticket> tickets, {
    required Map<int, Place> places,
    required DateTime now,
  }) async {
    if (!supported) return;
    await _channel.invokeMethod<void>('updateUpcomingWidget', {
      'rows': jsonEncode(rows(tickets, places: places, now: now)),
    });
  }
}
