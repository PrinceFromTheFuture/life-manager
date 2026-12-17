import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shopping_list/apps/calendar/data/calendar_migrations.dart';
import 'package:shopping_list/apps/calendar/data/calendar_repository.dart';
import 'package:shopping_list/apps/calendar/data/expand/weekdays.dart';
import 'package:shopping_list/apps/calendar/data/models/block.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/reminder.dart';
import 'package:shopping_list/apps/calendar/data/models/series.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_plan.dart';
import 'package:shopping_list/core/db/database.dart';
import 'package:shopping_list/core/db/migration.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Ticket _ticket(
  String key,
  DateTime startsAt, {
  int? remind,
  int? locationId,
  String? inkId,
}) =>
    Ticket(
      key: key,
      title: key,
      startsAt: startsAt,
      originalStart: startsAt,
      durationMinutes: 45,
      locationId: locationId,
      inkId: inkId,
      reminder: remind == null ? Reminder.none : Reminder([remind]),
    );

void main() {
  group('the plan', () {
    final now = DateTime(2031, 4, 16, 9);

    test('fires each reminder its lead before the start, nearest first', () {
      final plan = ReminderPlan.build(
        [
          _ticket('late', DateTime(2031, 4, 16, 18), remind: 60),
          _ticket('soon', DateTime(2031, 4, 16, 10), remind: 10),
          _ticket('silent', DateTime(2031, 4, 16, 11)),
        ],
        places: const {},
        now: now,
      );

      expect([for (final p in plan) p.payload.key], ['soon', 'late']);
      expect(plan.first.fireAt, DateTime(2031, 4, 16, 9, 50));
      expect(plan.last.fireAt, DateTime(2031, 4, 16, 17));
    });

    test('skips a reminder whose moment has already passed', () {
      final plan = ReminderPlan.build(
        [_ticket('started', DateTime(2031, 4, 16, 9, 5), remind: 10)],
        places: const {},
        now: now,
      );
      expect(plan, isEmpty);
    });

    test('carries the place, and its ink when the event has none', () {
      final place = Place(
        id: 3,
        title: 'Gym',
        iconId: 'gym',
        inkId: 'pine',
        latitude: 0,
        longitude: 0,
        createdAt: DateTime(2031),
      );
      final plan = ReminderPlan.build(
        [_ticket('lift', DateTime(2031, 4, 16, 12), remind: 0, locationId: 3)],
        places: {3: place},
        now: now,
      );
      final payload = plan.single.payload;
      expect(payload.placeTitle, 'Gym');
      expect(payload.inkId, 'pine');
      expect(payload.iconId, 'gym');
      expect(payload.when, '12:00–12:45 · Gym');
    });

    test('keeps only the nearest when there are too many', () {
      final plan = ReminderPlan.build(
        [
          for (var i = 0; i < ReminderPlan.limit + 10; i++)
            _ticket('e$i', now.add(Duration(hours: i + 1)), remind: 5),
        ],
        places: const {},
        now: now,
      );
      expect(plan, hasLength(ReminderPlan.limit));
      expect(plan.last.payload.key, 'e${ReminderPlan.limit - 1}');
    });

    test('ids are stable, positive, and a snooze has its own', () {
      final a = ReminderPlan.idFor('series:4:1900000000000');
      expect(a, ReminderPlan.idFor('series:4:1900000000000'));
      expect(a, isNonNegative);
      expect(a, lessThan(1 << 31));
      expect(ReminderPlan.idFor('block:1'), isNot(ReminderPlan.idFor('block:2')));

      final payload = ReminderPlan.build(
        [_ticket('block:1', DateTime(2031, 4, 16, 12), remind: 5)],
        places: const {},
        now: now,
      ).single.payload;
      expect(payload.asSnoozed().id, isNot(payload.id));
    });

    test('a payload survives the trip through the notification', () {
      final payload = ReminderPayload(
        key: 'block:9',
        title: 'Dentist',
        startsAt: DateTime(2031, 4, 16, 15, 30),
        durationMinutes: 50,
        lead: 30,
        inkId: 'wine',
        iconId: 'heart',
        placeId: 2,
        placeTitle: 'Clinic',
      );
      final back = ReminderPayload.decode(payload.encode())!;
      expect(back.key, payload.key);
      expect(back.title, 'Dentist');
      expect(back.startsAt, payload.startsAt);
      expect(back.durationMinutes, 50);
      expect(back.lead, 30);
      expect(back.inkId, 'wine');
      expect(back.placeId, 2);
      expect(back.snoozed, isFalse);
      expect(ReminderPayload.decode(payload.asSnoozed().encode())!.snoozed, isTrue);
      // The activity looks for exactly this before showing over the lock screen.
      expect(payload.encode(), contains('"app":"calendar.reminder"'));
    });

    test('anything else in the shade is not a calendar reminder', () {
      expect(ReminderPayload.decode(null), isNull);
      expect(ReminderPayload.decode('{"app":"groceries"}'), isNull);
      expect(ReminderPayload.decode('not json'), isNull);
    });
  });

  group('describing a reminder', () {
    test('reads the way the form prints it', () {
      expect(Reminder.none.describe(), 'None');
      expect(const Reminder([0]).describe(), 'At the start');
      expect(const Reminder([10]).describe(), '10 min before');
      expect(const Reminder([60]).describe(), '1 hour before');
      expect(const Reminder([1440]).describe(), '1 day before');
      expect(Reminder.standard.describe(), '30 min, 1 day before');
      expect(const Reminder([0, 10, 120]).describe(), 'At the start, 10 min, 2 hours before');
    });

    test('leads toggle on and off, and stay in order', () {
      final r = Reminder.standard.toggle(5).toggle(1440).toggle(0);
      expect(r.leads, [0, 5, 30]);
      expect(Reminder.decode(r.encode()), r);
      expect(Reminder.decode(''), Reminder.none);
      expect(Reminder.decode(null), Reminder.standard);
      expect(Reminder.decode('1440, 30,30,x'), Reminder.standard);
    });
  });

  group('storage', () {
    late AppDatabase database;
    late CalendarRepository repo;

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      database = await AppDatabase.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        modules: [calendarMigrations],
      );
      repo = CalendarRepository(database);
    });

    tearDown(() async => database.close());

    test('a block keeps its reminder, and a move does not drop it', () async {
      final saved = await repo.addBlock(
        Block(
          title: 'Call',
          startsAt: DateTime(2031, 4, 16, 10),
          durationMinutes: 30,
          reminder: const Reminder([15]),
          createdAt: DateTime(2031),
        ),
      );
      var ticket = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(ticket.reminder.leads, [15]);

      await repo.reschedule(ticket, startsAt: DateTime(2031, 4, 16, 14), durationMinutes: 30);
      ticket = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(ticket.startsAt, DateTime(2031, 4, 16, 14));
      expect(ticket.reminder, const Reminder([15]));

      await repo.updateBlock(saved.copyWith(reminder: Reminder.none));
      ticket = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(ticket.reminder.isOn, isFalse);
    });

    test('a new event reminds 30 minutes and a day before', () async {
      await repo.addBlock(
        Block(
          title: 'Lunch',
          startsAt: DateTime(2031, 4, 16, 13),
          durationMinutes: 60,
          createdAt: DateTime(2031),
        ),
      );
      final ticket = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(ticket.reminder, Reminder.standard);
    });

    test('a reminder chosen before many were allowed joins the standard ones', () async {
      final dir = await Directory.systemTemp.createTemp('calendar_v3');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/spindle.db';
      final v3 = ModuleMigrations(
        moduleId: calendarMigrations.moduleId,
        migrations: calendarMigrations.migrations.where((m) => m.version <= 3).toList(),
      );
      final old = await AppDatabase.open(factory: databaseFactoryFfi, path: path, modules: [v3]);
      Future<void> insert(String title, int? lead) => old.db.insert('calendar_blocks', {
            'title': title,
            'starts_at': DateTime(2031, 4, 16, title == 'Chosen' ? 9 : 11).millisecondsSinceEpoch,
            'duration_minutes': 30,
            'created_at': 0,
            'remind_minutes': lead,
          });
      await insert('Chosen', 10);
      await insert('Untouched', null);
      await old.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        path: path,
        modules: [calendarMigrations],
      );
      addTearDown(upgraded.close);
      final tickets = await CalendarRepository(upgraded).ticketsOnDay(DateTime(2031, 4, 16));
      expect(tickets.firstWhere((t) => t.title == 'Chosen').reminder.leads, [10, 30, 1440]);
      expect(tickets.firstWhere((t) => t.title == 'Untouched').reminder, Reminder.standard);
    });

    test('every time of a routine reminds, moved ones too', () async {
      await repo.addSeries(
        Series(
          title: 'Gym',
          startMinutes: 7 * 60,
          durationMinutes: 60,
          weekdays: Weekdays.wednesday,
          startsOn: DateTime(2031, 4, 1),
          reminder: const Reminder([30]),
          createdAt: DateTime(2031),
        ),
      );
      final first = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(first.reminder.leads, [30]);

      await repo.reschedule(first, startsAt: DateTime(2031, 4, 16, 9), durationMinutes: 60);
      final moved = (await repo.ticketsOnDay(DateTime(2031, 4, 16))).single;
      expect(moved.overridden, isTrue);
      expect(moved.reminder.leads, [30]);
      expect((await repo.ticketsOnDay(DateTime(2031, 4, 23))).single.reminder.leads, [30]);
    });
  });
}
