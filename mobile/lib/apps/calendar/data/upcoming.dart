import 'package:intl/intl.dart';

import 'package:shopping_list/apps/calendar/data/expand/days.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';

/// What is next, for the surfaces outside the calendar: the home card and
/// the phone's home-screen widget. Both read it the same way.
abstract final class Upcoming {
  /// How far ahead either looks.
  static const Duration horizon = Duration(days: 7);

  static final DateFormat _weekday = DateFormat('EEE d');

  /// Under way or still to start, soonest first.
  static List<Ticket> after(DateTime now, Iterable<Ticket> tickets, {int? limit}) {
    final coming = [
      for (final ticket in tickets)
        if (ticket.endsAt.isAfter(now)) ticket,
    ]..sort((a, b) {
        final byStart = a.startsAt.compareTo(b.startsAt);
        return byStart != 0 ? byStart : a.endsAt.compareTo(b.endsAt);
      });
    if (limit == null || coming.length <= limit) return coming;
    return coming.sublist(0, limit);
  }

  static bool isUnderway(Ticket ticket, DateTime now) =>
      !ticket.startsAt.isAfter(now) && ticket.endsAt.isAfter(now);

  /// Share of an under-way ticket already behind [now]; 0 before it starts.
  static double elapsed(Ticket ticket, DateTime now) {
    if (!isUnderway(ticket, now)) return 0;
    final total = ticket.endsAt.difference(ticket.startsAt).inSeconds;
    if (total <= 0) return 0;
    return now.difference(ticket.startsAt).inSeconds / total;
  }

  /// `Now`, `Today`, `Tomorrow`, or `Mon 12`.
  static String dayLabel(Ticket ticket, DateTime now) {
    if (isUnderway(ticket, now)) return 'Now';
    final days = Days.between(now, ticket.startsAt);
    if (days <= 0) return 'Today';
    if (days == 1) return 'Tomorrow';
    return _weekday.format(ticket.startsAt);
  }
}
