import 'package:flutter/material.dart';

import 'package:shopping_list/apps/calendar/data/expand/days.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/ui/grid/day_column.dart';
import 'package:shopping_list/apps/calendar/ui/grid/day_snap_physics.dart';
import 'package:shopping_list/apps/calendar/ui/grid/grid_metrics.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';

/// One week of columns.
///
/// The body is a horizontal scroller around a vertical one, both locked to
/// their axis. The days are named by the week strip above, whose lens follows
/// this scroller.
class WeekBody extends StatefulWidget {
  const WeekBody({
    super.key,
    required this.week,
    required this.tickets,
    required this.places,
    required this.columns,
    required this.scale,
    required this.gate,
    required this.now,
    required this.actions,
    required this.initialH,
    required this.initialV,
    required this.onScroll,
    this.liftKey,
    this.ghost,
  });

  final DateTime week;
  final List<Ticket> tickets;
  final Map<int, Place> places;
  final ColumnScale columns;
  final TimeScale scale;
  final SnapGate gate;
  final DateTime now;
  final ColumnActions actions;
  final double initialH;
  final double initialV;

  /// Called on every scroll of either axis. The grid only listens to the
  /// active body.
  final VoidCallback onScroll;
  final String? liftKey;
  final Ghost? ghost;

  @override
  State<WeekBody> createState() => WeekBodyState();
}

class WeekBodyState extends State<WeekBody> {
  late final ScrollController horizontal =
      ScrollController(initialScrollOffset: widget.initialH)
        ..addListener(widget.onScroll);
  late final ScrollController vertical =
      ScrollController(initialScrollOffset: widget.initialV)
        ..addListener(widget.onScroll);

  double get h => horizontal.hasClients ? horizontal.offset : widget.initialH;

  double get v => vertical.hasClients ? vertical.offset : widget.initialV;

  @override
  void dispose() {
    horizontal.dispose();
    vertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final columns = widget.columns;
    final compact = columns.days >= GridMetrics.compactDensity;
    final days = Days.weekOf(widget.week);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ColoredBox(color: Night.line, child: SizedBox(height: 1)),
        Expanded(
          child: SingleChildScrollView(
            controller: horizontal,
            scrollDirection: Axis.horizontal,
            physics: DaySnapPhysics(gate: widget.gate),
            child: SizedBox(
              width: columns.content,
              child: SingleChildScrollView(
                controller: vertical,
                child: SizedBox(
                  height: widget.scale.dayHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final day in days)
                        DayColumn(
                          key: ValueKey(day),
                          day: day,
                          tickets: widget.tickets,
                          places: widget.places,
                          width: columns.width,
                          scale: widget.scale,
                          now: widget.now,
                          compact: compact,
                          actions: widget.actions,
                          liftKey: widget.liftKey,
                          ghost: widget.ghost,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
