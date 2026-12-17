import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/data/upcoming.dart';
import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';
import 'package:shopping_list/apps/calendar/widget/upcoming_widget.dart';
import 'package:shopping_list/apps/home/ui/upcoming_card.dart';
import 'package:shopping_list/core/design/stamp_ink.dart';

Ticket _ticket(String title, DateTime start, {int minutes = 60, int? place, String? ink}) => Ticket(
      key: 'block:$title',
      title: title,
      startsAt: start,
      originalStart: start,
      durationMinutes: minutes,
      locationId: place,
      inkId: ink,
    );

void main() {
  final now = DateTime(2026, 10, 6, 10, 0);

  group('Upcoming', () {
    test('keeps what is under way or still to come, soonest first', () {
      final coming = Upcoming.after(now, [
        _ticket('Later', DateTime(2026, 10, 6, 15)),
        _ticket('Done', DateTime(2026, 10, 6, 8)),
        _ticket('Underway', DateTime(2026, 10, 6, 9, 30)),
        _ticket('Next', DateTime(2026, 10, 6, 11)),
      ]);
      expect([for (final t in coming) t.title], ['Underway', 'Next', 'Later']);
      expect(Upcoming.after(now, coming, limit: 2), hasLength(2));
    });

    test('says Now, Today, Tomorrow, then the weekday', () {
      String label(DateTime start) => Upcoming.dayLabel(_ticket('x', start), now);
      expect(label(DateTime(2026, 10, 6, 9, 30)), 'Now');
      expect(label(DateTime(2026, 10, 6, 18)), 'Today');
      expect(label(DateTime(2026, 10, 7, 0, 30)), 'Tomorrow');
      expect(label(DateTime(2026, 10, 9, 8)), 'Fri 9');
    });

    test('measures how much of an event is behind it', () {
      expect(Upcoming.elapsed(_ticket('x', DateTime(2026, 10, 6, 9, 30)), now), 0.5);
      expect(Upcoming.elapsed(_ticket('x', DateTime(2026, 10, 6, 11)), now), 0);
    });
  });

  test('every ink prints deep enough for white type', () {
    double contrast(Color c) => 1.05 / (c.computeLuminance() + 0.05);
    for (final ink in StampInk.all) {
      expect(contrast(Night.deep(ink)), greaterThan(5.5), reason: ink.label);
    }
    expect(contrast(Night.graphite), greaterThan(5.5));
  });

  test('the home-screen widget gets a week, in ink, with places by name', () {
    final gym = Place(
      id: 3,
      title: 'Holmes Place',
      iconId: 'gym',
      inkId: 'pine',
      latitude: 32.1,
      longitude: 34.8,
      createdAt: DateTime(2026),
    );
    final rows = UpcomingWidget.rows(
      [
        _ticket('Gym', DateTime(2026, 10, 6, 12), place: 3),
        _ticket('Call', DateTime(2026, 10, 6, 14), ink: 'carmine'),
        _ticket('Far off', DateTime(2026, 10, 20, 9)),
        _ticket('Done', DateTime(2026, 10, 6, 7)),
      ],
      places: {3: gym},
      now: now,
    );
    expect([for (final row in rows) row['title']], ['Gym', 'Call']);
    expect(rows.first['place'], 'Holmes Place');
    expect(rows.first['ink'], Night.deep(StampInk.pine).toARGB32());
    expect(rows.last['ink'], Night.deep(StampInk.carmine).toARGB32());
    expect(rows.first['start'], DateTime(2026, 10, 6, 12).millisecondsSinceEpoch);
  });

  testWidgets('the home card files rows under their day and packs what fits', (tester) async {
    final today = DateTime.now();
    DateTime on(int days, int hour) => DateTime(today.year, today.month, today.day + days, hour);
    final tickets = [
      _ticket('Event 0', on(1, 9), minutes: 45, ink: 'pine'),
      _ticket('Event 1', on(1, 11), ink: 'ledger'),
      _ticket('Event 2', on(1, 13), minutes: 90, ink: 'pine'),
      _ticket('Event 3', on(2, 9), ink: 'ledger'),
      _ticket('Event 4', on(2, 11)),
      _ticket('Event 5', on(3, 9)),
      _ticket('Over', today.subtract(const Duration(hours: 3)), minutes: 30),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          upcomingTicketsProvider.overrideWith((ref) async => tickets),
          placesProvider.overrideWith((ref) async => const <Place>[]),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 260, height: 300, child: UpcomingCard(onTap: () {})),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Over'), findsNothing);
    expect(find.text('TOMORROW'), findsOneWidget);
    expect(find.text('Event 3'), findsNothing, reason: 'its day rule and row would overflow');
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('45M'), findsOneWidget);
    expect(find.text('1H30'), findsOneWidget);
    final heights = {
      for (var i = 0; i < 3; i++)
        tester
            .getSize(
              find.ancestor(of: find.text('Event $i'), matching: find.byType(SizedBox)).first,
            )
            .height,
    };
    expect(heights, {UpcomingCard.rowHeight});
  });
}
