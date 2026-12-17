import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:shopping_list/apps/calendar/data/expand/days.dart';
import 'package:shopping_list/apps/calendar/data/expand/weekdays.dart';
import 'package:shopping_list/apps/calendar/data/models/block.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/reminder.dart';
import 'package:shopping_list/apps/calendar/data/models/series.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_plan.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_screen.dart';
import 'package:shopping_list/apps/calendar/reminders/reminder_service.dart';
import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/calendar/ui/calendar_screen.dart';
import 'package:shopping_list/apps/calendar/ui/drawer/event_drawer.dart';
import 'package:shopping_list/apps/calendar/ui/drawer/time_picker_view.dart';
import 'package:shopping_list/apps/calendar/ui/grid/grid_metrics.dart';
import 'package:shopping_list/core/settings/api_keys.dart';
import 'package:shopping_list/apps/calendar/ui/grid/week_grid.dart';
import 'package:shopping_list/apps/calendar/ui/grid/week_nav.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';
import 'package:shopping_list/apps/calendar/ui/week_strip.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/widgets/multi_view_drawer.dart';

/// A week that never contains today, so the grid opens on Sunday.
final DateTime _week = Days.startOfWeek(DateTime(2031, 3, 12));

final Finder _candidate = find.byWidgetPredicate(
  (w) =>
      w is Semantics &&
      (w.properties.label?.startsWith('Candidate time') ?? false),
);

List<Override> get _empty => [
      weekTicketsProvider.overrideWith((ref, week) async => const <Ticket>[]),
      monthTicketsProvider.overrideWith((ref, month) async => const <Ticket>[]),
      placesProvider.overrideWith((ref) async => const <Place>[]),
    ];

/// Writes are recorded rather than stored; the grid's own state is under test.
class _Recorder extends CalendarController {
  _Recorder(super.ref);

  DateTime? moved;
  int? movedMinutes;
  Ticket? undone;
  Block? added;

  @override
  Future<void> reschedule(
    Ticket ticket, {
    required DateTime startsAt,
    required int durationMinutes,
  }) async {
    moved = startsAt;
    movedMinutes = durationMinutes;
  }

  @override
  Future<void> undoMove(Ticket before) async => undone = before;

  @override
  Future<Block> addBlock({
    required String title,
    required DateTime startsAt,
    required int durationMinutes,
    int? locationId,
    String? note,
    String? inkId,
    String? iconId,
    Reminder reminder = Reminder.standard,
  }) async {
    return added = Block(
      id: 1,
      title: title,
      startsAt: startsAt,
      durationMinutes: durationMinutes,
      reminder: reminder,
      createdAt: DateTime.now(),
    );
  }

  int? deletedSeries;

  @override
  Future<void> deleteSeries(int id) async => deletedSeries = id;
}

/// Strip over grid, the way the calendar screen stacks them.
class _Calendar extends StatefulWidget {
  const _Calendar({required this.onNav, this.onCreate, this.onOpen});

  final ValueChanged<WeekNav> onNav;
  final Future<void> Function(DateTime start)? onCreate;
  final ValueChanged<Ticket>? onOpen;

  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> with TickerProviderStateMixin {
  late final WeekNav nav = WeekNav(vsync: this, week: _week);

  @override
  void initState() {
    super.initState();
    widget.onNav(nav);
  }

  @override
  void dispose() {
    nav.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        WeekStrip(
          key: const Key('strip'),
          nav: nav,
          loads: (_) => const [],
          onTapDay: (day) => nav.reveal(day),
        ),
        Expanded(
          child: WeekGrid(
            key: const Key('grid'),
            nav: nav,
            onOpenEvent: widget.onOpen ?? (_) {},
            onCreate: widget.onCreate ?? (_) async {},
          ),
        ),
      ],
    );
  }
}

Widget _app(Widget child, {bool reduced = false}) {
  return ProviderScope(
    overrides: _empty,
    child: MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: NightTheme(child: Scaffold(body: child)),
        ),
      ),
    ),
  );
}

Future<WeekNav> _pumpCalendar(WidgetTester tester,
    {bool reduced = false}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late WeekNav nav;
  await tester
      .pumpWidget(_app(_Calendar(onNav: (n) => nav = n), reduced: reduced));
  await tester.pumpAndSettle();
  return nav;
}

/// A slow drag across the grid body, slow enough that only distance counts.
Future<void> _pull(WidgetTester tester, double dx) async {
  final grid = tester.getRect(find.byKey(const Key('grid')));
  final gesture =
      await tester.startGesture(Offset(grid.center.dx, grid.center.dy));
  const steps = 40;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(dx / steps, 0));
    await tester.pump(const Duration(milliseconds: 40));
  }
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('edge pull', () {
    testWidgets('a long pull past Sunday pages back and lands on Saturday',
        (tester) async {
      final nav = await _pumpCalendar(tester);
      expect(nav.lens.value.firstDay, 0);

      await _pull(tester, 400);

      expect(nav.week, Days.addDays(_week, -7));
      final lens = nav.lens.value;
      expect(lens.shows(6), isTrue,
          reason: 'Saturday is the last column in view');
      expect(lens.start + lens.span, closeTo(7, 0.01));
    });

    testWidgets('pulling past Saturday pages forward and lands on Sunday',
        (tester) async {
      final nav = await _pumpCalendar(tester);
      await _pull(tester, 400);
      expect(nav.week, Days.addDays(_week, -7));

      await _pull(tester, -400);

      expect(nav.week, _week);
      expect(nav.lens.value.start, closeTo(0, 0.01));
    });

    testWidgets('a short pull springs back to the same week', (tester) async {
      final nav = await _pumpCalendar(tester);

      await _pull(tester, 40);

      expect(nav.week, _week);
      expect(nav.lens.value.start, closeTo(0, 0.01));
    });

    testWidgets('reduced motion switches the week without a slide',
        (tester) async {
      final nav = await _pumpCalendar(tester, reduced: true);
      final grid = tester.getRect(find.byKey(const Key('grid')));
      final gesture = await tester.startGesture(grid.center);
      for (var i = 0; i < 40; i++) {
        await gesture.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump();

      expect(nav.week, Days.addDays(_week, -7));
      expect(nav.transitioning, isFalse);
    });
  });

  group('week strip', () {
    testWidgets('a light swipe turns the week', (tester) async {
      final nav = await _pumpCalendar(tester);
      final strip = tester.getRect(find.byKey(const Key('strip')));

      await tester.timedDragFrom(strip.center, const Offset(-60, 0),
          const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(nav.week, Days.addDays(_week, 7));

      await tester.timedDragFrom(
          strip.center, const Offset(60, 0), const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(nav.week, _week);
    });

    testWidgets('a nudge under the threshold stays put', (tester) async {
      final nav = await _pumpCalendar(tester);
      final strip = tester.getRect(find.byKey(const Key('strip')));

      await tester.timedDragFrom(strip.center, const Offset(-20, 0),
          const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(nav.week, _week);
    });

    testWidgets('tapping a chip brings its column into view', (tester) async {
      final nav = await _pumpCalendar(tester);
      expect(nav.lens.value.shows(5), isFalse);

      await tester.tap(find.descendant(
          of: find.byKey(const Key('strip')),
          matching: find.text('${Days.addDays(_week, 5).day}')));
      await tester.pumpAndSettle();

      expect(nav.week, _week);
      expect(nav.lens.value.shows(5), isTrue);
    });
  });

  group('on the grid', () {
    _Recorder? recorder;
    late List<Ticket> tickets;
    var series = const <Series>[];

    Future<WeekNav> pumpWith(
      WidgetTester tester,
      List<Ticket> rows, {
      List<Series> routines = const [],
      ReminderAccess access = ReminderAccess.all,
    }) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(hidePaperSnacks);
      tickets = rows;
      recorder = null;
      series = routines;
      late WeekNav nav;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            weekTicketsProvider.overrideWith(
              (ref, week) async => week == _week ? tickets : const <Ticket>[],
            ),
            placesProvider.overrideWith((ref) async => const <Place>[]),
            seriesProvider.overrideWith((ref) async => series),
            reminderAccessProvider.overrideWith((ref) async => access),
            calendarControllerProvider
                .overrideWith((ref) => recorder = _Recorder(ref)),
          ],
          child: MaterialApp(
            home: NightTheme(
              child: Scaffold(
                body: Builder(
                  builder: (context) => _Calendar(
                    onNav: (n) => nav = n,
                    onCreate: (start) =>
                        showEventDrawer(context, startsAt: start),
                    onOpen: (ticket) => showEventDrawer(context, ticket: ticket),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return nav;
    }

    /// Near the time the grid opens on, so the card is on screen.
    DateTime visibleStart() {
      final now = DateTime.now();
      final minutes =
          GridMetrics.snap(Days.minutesOf(now) - 30, 15).clamp(0, 22 * 60);
      return Days.atMinutes(_week, minutes);
    }

    testWidgets(
        'long-press lifts an event, a drag moves it, and Undo puts it back',
        (tester) async {
      final start = visibleStart();
      await pumpWith(tester, [
        Ticket(
          key: 'block:1',
          title: 'Standup',
          startsAt: start,
          originalStart: start,
          durationMinutes: 60,
          blockId: 1,
        ),
      ]);

      final card = tester.getCenter(find.text('Standup'));
      final gesture = await tester.startGesture(card);
      await tester.pump(const Duration(milliseconds: 300));
      // 72 px an hour: 36 px is half an hour.
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(recorder!.moved, start.add(const Duration(minutes: 30)));
      expect(recorder!.movedMinutes, 60);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(recorder!.undone?.key, 'block:1');
    });

    testWidgets('a quick tap on an event does not lift it', (tester) async {
      final start = visibleStart();
      await pumpWith(tester, [
        Ticket(
          key: 'block:2',
          title: 'Lunch',
          startsAt: start,
          originalStart: start,
          durationMinutes: 60,
          blockId: 2,
        ),
      ]);

      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();

      expect(recorder?.moved, isNull);
    });

    testWidgets('tapping empty time opens a new event there and saves a block',
        (tester) async {
      await pumpWith(tester, const []);

      final grid = tester.getRect(find.byKey(const Key('grid')));
      await tester
          .tapAt(Offset(grid.left + GridMetrics.gutter + 30, grid.top + 200));
      await tester.pumpAndSettle();

      expect(find.text('New event'), findsOneWidget);
      expect(find.text('Repeat'), findsNothing, reason: 'repeating is for routines');
      await tester.enterText(find.byType(TextField).first, 'Dentist');
      await tester.pump();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(recorder?.added?.title, 'Dentist');
      final at = recorder!.added!.startsAt;
      expect(Days.isSameDay(at, _week), isTrue);
      expect(Days.minutesOf(at) % 15, 0);
      expect(find.text('New event'), findsNothing);
    });

    testWidgets('a new event reminds 30 min and a day before, and takes any others', (tester) async {
      await pumpWith(tester, const []);

      final grid = tester.getRect(find.byKey(const Key('grid')));
      await tester.tapAt(Offset(grid.left + GridMetrics.gutter + 30, grid.top + 200));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Flight');
      await tester.pump();
      expect(find.text('30 min, 1 day before'), findsOneWidget);

      await tester.tap(find.text('Remind'));
      await tester.pumpAndSettle();
      expect(find.text('Remind me'), findsOneWidget);
      await tester.tap(find.text('10 min before'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('1 day before'));
      await tester.tap(find.text('1 day before'));
      await tester.pumpAndSettle();
      expect(find.text('Allow it in Settings'), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(find.text('10 min, 30 min before'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(recorder!.added!.title, 'Flight');
      expect(recorder!.added!.reminder.leads, [10, 30]);
    });

    testWidgets('a reminder the phone would hold back points to Settings', (tester) async {
      await pumpWith(
        tester,
        const [],
        access: const ReminderAccess(notifications: true, exact: true, fullScreen: false),
      );

      final grid = tester.getRect(find.byKey(const Key('grid')));
      await tester.tapAt(Offset(grid.left + GridMetrics.gutter + 30, grid.top + 200));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remind'));
      await tester.pumpAndSettle();
      expect(find.text('Allow it in Settings'), findsOneWidget);

      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();
      expect(find.text('Allow it in Settings'), findsNothing);
      await tester.tap(find.text('5 min before'));
      await tester.pumpAndSettle();
      expect(
        find.text('This reminder will not open full screen while the phone is locked.'),
        findsOneWidget,
      );
      expect(find.text('Allow it in Settings'), findsOneWidget);
    });

    testWidgets('a routine can be deleted from any of its times', (tester) async {
      final start = visibleStart();
      await pumpWith(
        tester,
        [
          Ticket(
            key: 'series:4:${start.millisecondsSinceEpoch}',
            title: 'Gym',
            startsAt: start,
            originalStart: start,
            durationMinutes: 60,
            seriesId: 4,
          ),
        ],
        routines: [
          Series(
            id: 4,
            title: 'Gym',
            startMinutes: Days.minutesOf(start),
            durationMinutes: 60,
            weekdays: Weekdays.bitFor(start),
            startsOn: _week,
            createdAt: _week,
          ),
        ],
      );

      await tester.tap(find.text('Gym'));
      await tester.pumpAndSettle();
      final delete = find.text('Delete routine');
      await tester.ensureVisible(delete);
      await tester.pumpAndSettle();
      await tester.tap(delete);
      await tester.pumpAndSettle();

      expect(find.textContaining('Every time goes'), findsOneWidget);
      expect(find.text('Skip this time'), findsOneWidget);
      await tester.tap(find.text('Delete routine').last);
      await tester.pumpAndSettle();

      expect(recorder!.deletedSeries, 4);
      expect(find.textContaining('Every time goes'), findsNothing);
      expect(find.text('Gym deleted'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('zoom', () {
    Future<void> pinch(WidgetTester tester, Offset a, Offset b, Offset toA, Offset toB) async {
      final one = await tester.startGesture(a, pointer: 7);
      final two = await tester.startGesture(b, pointer: 8);
      for (var i = 1; i <= 10; i++) {
        await one.moveTo(Offset.lerp(a, toA, i / 10)!);
        await two.moveTo(Offset.lerp(b, toB, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await one.up();
      await two.up();
      await tester.pumpAndSettle();
    }

    testWidgets('pinching the hours shut fits the whole day on screen', (tester) async {
      await _pumpCalendar(tester);
      final grid = tester.getRect(find.byKey(const Key('grid')));
      final x = grid.left + GridMetrics.gutter + 80;
      // Before the pinch the day does not fit: one end or the other is off
      // screen. Which end depends on the time of day the grid opened on (it
      // scrolls to now), so both are allowed.
      final lateBefore = tester.getRect(find.text('23:00'));
      final earlyBefore = tester.getRect(find.text('01:00'));
      expect(lateBefore.bottom > grid.bottom || earlyBefore.top < grid.top, isTrue);

      await pinch(
        tester,
        Offset(x, grid.top + 150),
        Offset(x, grid.top + 550),
        Offset(x, grid.top + 340),
        Offset(x, grid.top + 360),
      );

      final late = tester.getRect(find.text('23:00'));
      final early = tester.getRect(find.text('01:00'));
      expect(late.bottom, lessThanOrEqualTo(grid.bottom));
      expect(early.top, greaterThanOrEqualTo(grid.top));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with all seven days across, a pull still turns the week', (tester) async {
      final nav = await _pumpCalendar(tester);
      final grid = tester.getRect(find.byKey(const Key('grid')));
      final y = grid.center.dy;

      await pinch(
        tester,
        Offset(grid.left + 90, y),
        Offset(grid.right - 20, y),
        Offset(grid.center.dx - 20, y),
        Offset(grid.center.dx + 20, y),
      );
      expect(nav.lens.value.span, closeTo(7, 0.01));

      await _pull(tester, -400);
      expect(nav.week, Days.addDays(_week, 7));

      await _pull(tester, 400);
      expect(nav.week, _week);
    });

    testWidgets('one day across rests on a whole day, and a fling turns exactly one', (tester) async {
      final nav = await _pumpCalendar(tester);
      final grid = tester.getRect(find.byKey(const Key('grid')));
      final y = grid.center.dy;
      final cx = grid.left + GridMetrics.gutter + 60;

      bool onDay(double start) => (start - start.roundToDouble()).abs() < 0.001;

      await pinch(
        tester,
        Offset(cx - 30, y),
        Offset(cx + 30, y),
        Offset(grid.left + GridMetrics.gutter + 4, y),
        Offset(grid.right - 4, y),
      );
      expect(nav.lens.value.span, closeTo(1, 0.01));
      expect(onDay(nav.lens.value.start), isTrue, reason: 'rests at ${nav.lens.value.start}');

      final day = nav.lens.value.start.round();
      await tester.fling(find.byKey(const Key('grid')), const Offset(-300, 0), 4000);
      await tester.pumpAndSettle();
      expect(nav.lens.value.start, closeTo(day + 1, 0.001));

      await pinch(
        tester,
        Offset(grid.left + GridMetrics.gutter + 10, y),
        Offset(grid.right - 10, y),
        Offset(cx - 20, y),
        Offset(cx + 20, y),
      );
      expect(nav.lens.value.span, isNot(closeTo(1, 0.01)));
      final start = nav.lens.value.start;
      expect(onDay(start) || nav.lens.value.start + nav.lens.value.span >= 6.999, isTrue,
          reason: 'rests at $start');
    });
  });

  group('reminder screen', () {
    final payload = ReminderPayload(
      key: 'block:5',
      title: 'Dinner with Dana',
      startsAt: DateTime.now().add(const Duration(minutes: 9, seconds: 30)),
      durationMinutes: 90,
      lead: 10,
      inkId: 'wine',
      iconId: 'heart',
      placeId: 2,
      placeTitle: 'Café Noir',
    );

    Future<void> open(WidgetTester tester, {bool reduced = false}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(ReminderScreen.route(payload)),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('names the event, counts down, and Dismiss closes it', (tester) async {
      await open(tester);

      expect(find.text('Dinner with Dana'), findsOneWidget);
      expect(find.text('in 10 min'), findsOneWidget);
      expect(find.textContaining('REMINDER · 10 MIN BEFORE'), findsOneWidget);
      expect(find.bySemanticsLabel('Directions to Café Noir'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Dismiss'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Dinner with Dana'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('holds still under reduced motion', (tester) async {
      await open(tester, reduced: true);
      expect(find.text('Dinner with Dana'), findsOneWidget);
      // Nothing drifts or rings: the only frames left are the clock's.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.tap(find.bySemanticsLabel('Snooze 10 minutes'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Dinner with Dana'), findsNothing);
    });
  });

  testWidgets('the screen and every drawer render without layout errors',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(hidePaperSnacks);
    final now = DateTime.now();
    final start = Days.atMinutes(
        now, GridMetrics.snap(Days.minutesOf(now) - 30, 15).clamp(0, 22 * 60));
    final routine = Series(
      id: 4,
      title: 'Gym',
      startMinutes: 7 * 60,
      durationMinutes: 60,
      weekdays: Weekdays.monday | Weekdays.thursday,
      startsOn: DateTime(2026),
      createdAt: DateTime(2026),
    );
    final place = Place(
      id: 9,
      title: 'Home',
      iconId: 'home',
      inkId: 'teal',
      latitude: 32.08,
      longitude: 34.78,
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          weekTicketsProvider.overrideWith(
            (ref, week) async => [
              Ticket(
                key: 'block:1',
                title: 'Standup',
                startsAt: start,
                originalStart: start,
                durationMinutes: 45,
                locationId: 9,
                note: 'Bring the plan',
                blockId: 1,
              ),
            ],
          ),
          monthTicketsProvider
              .overrideWith((ref, month) async => const <Ticket>[]),
          placesProvider.overrideWith((ref) async => [place]),
          seriesProvider.overrideWith((ref) async => [routine]),
          apiKeyStoreProvider.overrideWithValue(const _NoKeys()),
        ],
        child: const MaterialApp(home: CalendarScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Standup'), findsWidgets);

    Future<void> close() async {
      await tester.tapAt(const Offset(195, 30));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byWidgetPredicate((w) =>
        w is Semantics && w.properties.label?.endsWith('open month') == true));
    await tester.pumpAndSettle();
    expect(find.text('Today'), findsWidgets);
    await close();

    await tester.tap(find.bySemanticsLabel('Routines'));
    await tester.pumpAndSettle();
    expect(find.text('Gym'), findsOneWidget);
    await tester.tap(find.text('Gym'));
    await tester.pumpAndSettle();
    expect(find.text('Routine'), findsOneWidget);
    await tester.tap(find.text('Repeat'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly'), findsOneWidget);
    await close();

    await tester.tap(find.bySemanticsLabel('Places'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    expect(find.text('Place'), findsOneWidget);
    await close();

    await tester.tap(find.text('Standup').first);
    await tester.pumpAndSettle();
    expect(find.text('Navigate'), findsOneWidget);
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Move ·'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stamp'));
    await tester.pumpAndSettle();
    expect(find.text('MARK'), findsOneWidget);
    await close();

    expect(find.bySemanticsLabel('New event'), findsNothing);
  });

  group('time picker', () {
    Future<TimePickerViewState> pumpPicker(WidgetTester tester,
        {required void Function(DateTime, int) onConfirm}) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showMultiViewDrawer<void>(
                  context: context,
                  initial: 'time',
                  views: {
                    'time': DrawerView(
                      heightFactor: 0.82,
                      builder: (_) => TimePickerView(
                        start: Days.atMinutes(_week, 9 * 60),
                        duration: 60,
                        onConfirm: onConfirm,
                      ),
                    ),
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return tester.state<TimePickerViewState>(find.byType(TimePickerView));
    }

    testWidgets('dragging the candidate moves it in five minute steps',
        (tester) async {
      final picker = await pumpPicker(tester, onConfirm: (_, __) {});
      expect(picker.start, 9 * 60);

      final block = _candidate;
      final top = tester.getRect(block).topCenter + const Offset(0, 20);
      final gesture = await tester.startGesture(top);
      // 72 px an hour: 13 px is 10.8 minutes, which snaps to 10.
      await gesture.moveBy(const Offset(0, 13));
      await tester.pump();
      expect(picker.start, 9 * 60 + 10);
      expect(picker.start % 5, 0);

      await gesture.moveBy(const Offset(0, 4));
      await tester.pump();
      expect(picker.start % 5, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(picker.duration, 60);
    });

    testWidgets('the bottom edge stretches the duration in five minute steps',
        (tester) async {
      final picker = await pumpPicker(tester, onConfirm: (_, __) {});
      final block = _candidate;
      final edge = tester.getRect(block).bottomCenter - const Offset(0, 6);
      final gesture = await tester.startGesture(edge);
      await gesture.moveBy(const Offset(0, 37));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(picker.start, 9 * 60);
      expect(picker.duration, 90);
    });

    testWidgets('confirm returns the day, start and duration', (tester) async {
      DateTime? start;
      int? duration;
      await pumpPicker(tester, onConfirm: (s, d) {
        start = s;
        duration = d;
      });

      await tester.tap(find.textContaining('Set time'));
      await tester.pump();

      expect(start, Days.atMinutes(_week, 9 * 60));
      expect(duration, 60);
    });
  });
}

class _NoKeys extends ApiKeyStore {
  const _NoKeys() : super(const FlutterSecureStorage());

  @override
  Future<String?> read(ApiKeyKind kind) async => null;
}
