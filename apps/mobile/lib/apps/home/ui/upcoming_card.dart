import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';

import 'package:shopping_list/apps/calendar/data/clock.dart';
import 'package:shopping_list/apps/calendar/data/expand/days.dart';
import 'package:shopping_list/apps/calendar/data/models/place.dart';
import 'package:shopping_list/apps/calendar/data/models/place_mark.dart';
import 'package:shopping_list/apps/calendar/data/models/ticket.dart';
import 'package:shopping_list/apps/calendar/data/upcoming.dart';
import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/calendar/ui/night.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/tokens.dart';

/// The next things to be at, soonest first, filed under their day and
/// printed in their own ink.
///
/// Fills the height it is given: as many rows as fit, every row the same
/// height whatever it holds, and a count of the rest.
class UpcomingCard extends ConsumerStatefulWidget {
  const UpcomingCard({super.key, required this.onTap});

  final VoidCallback onTap;

  static const double rowHeight = 52;
  static const double gap = 6;
  static const double dayHeight = 14;
  static const double dayGap = 12;

  @override
  ConsumerState<UpcomingCard> createState() => _UpcomingCardState();
}

class _UpcomingCardState extends ConsumerState<UpcomingCard> {
  late DateTime _now = DateTime.now();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      final now = DateTime.now();
      if (!Days.isSameDay(now, _now)) ref.invalidate(upcomingTicketsProvider);
      setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loaded = ref.watch(upcomingTicketsProvider);
    final places = {
      for (final place in ref.watch(placesProvider).valueOrNull ?? const <Place>[])
        if (place.id != null) place.id!: place,
    };
    final coming = Upcoming.after(_now, loaded.valueOrNull ?? const []);

    return Material(
      color: HomePalette.tile,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
          child: LayoutBuilder(
            builder: (context, box) {
              final packed = _pack(coming, box.maxHeight - _Eyebrow.height);
              final more = coming.length - packed.rows;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Eyebrow(more: more),
                  if (coming.isEmpty)
                    Expanded(child: _Empty(loading: loaded.isLoading))
                  else
                    for (final entry in packed.entries)
                      if (entry.ticket case final ticket?)
                        Padding(
                          padding: EdgeInsets.only(top: entry.first ? 0 : UpcomingCard.gap),
                          child: _UpcomingRow(
                            ticket: ticket,
                            place: places[ticket.locationId],
                            now: _now,
                          ),
                        )
                      else
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            4,
                            entry.first ? 0 : UpcomingCard.dayGap,
                            2,
                            UpcomingCard.gap + 2,
                          ),
                          child: _DayRule(label: entry.day!),
                        ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Day rules and rows, in order, until the next would not fit.
  ({List<_Entry> entries, int rows}) _pack(List<Ticket> coming, double height) {
    final entries = <_Entry>[];
    var used = 0.0;
    var rows = 0;
    String? day;
    for (final ticket in coming) {
      final label = _dayOf(ticket);
      final opens = label != day;
      final rule = opens
          ? (entries.isEmpty ? 0 : UpcomingCard.dayGap) +
              UpcomingCard.dayHeight +
              UpcomingCard.gap +
              2
          : 0.0;
      final row = UpcomingCard.rowHeight + (opens ? 0 : UpcomingCard.gap);
      if (used + rule + row > height) break;
      if (opens) {
        entries.add(_Entry.day(label, first: entries.isEmpty));
        day = label;
      }
      entries.add(_Entry.row(ticket, first: opens));
      used += rule + row;
      rows++;
    }
    return (entries: entries, rows: rows);
  }

  /// What is under way files under today, whenever it began.
  String _dayOf(Ticket ticket) {
    if (Upcoming.isUnderway(ticket, _now)) return 'Today';
    return Upcoming.dayLabel(ticket, _now);
  }
}

class _Entry {
  const _Entry.day(String this.day, {required this.first}) : ticket = null;
  const _Entry.row(Ticket this.ticket, {required this.first}) : day = null;

  final String? day;
  final Ticket? ticket;
  final bool first;
}

class _Eyebrow extends StatelessWidget {
  const _Eyebrow({required this.more});

  final int more;

  static const double height = 25;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('UPCOMING', style: _eyebrow),
            const Spacer(),
            if (more > 0) Text('+$more', style: _eyebrow.copyWith(color: HomePalette.bone)),
          ],
        ),
      ),
    );
  }
}

class _DayRule extends StatelessWidget {
  const _DayRule({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: UpcomingCard.dayHeight,
      child: Row(
        children: [
          Text(
            label.toUpperCase(),
            style: _eyebrow.copyWith(fontSize: 10, color: HomePalette.bone),
          ),
          const SizedBox(width: 8),
          const Expanded(child: Divider(height: 1, thickness: 1, color: HomePalette.line)),
        ],
      ),
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({required this.ticket, required this.place, required this.now});

  final Ticket ticket;
  final Place? place;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final ink = Night.inkOf(ticket, place);
    final mark = ticket.iconId != null ? PlaceMark.byId(ticket.iconId) : place?.mark;
    final elapsed = Upcoming.elapsed(ticket, now);
    final underway = Upcoming.isUnderway(ticket, now);
    const type = Night.onInk;
    final quiet = type.withValues(alpha: 0.72);
    final detail = place?.title ?? Clock.span(ticket.startsAt, ticket.durationMinutes);

    return Semantics(
      label: '${Upcoming.dayLabel(ticket, now)} ${Clock.hm(ticket.startsAt)}, ${ticket.title}',
      excludeSemantics: true,
      child: SizedBox(
        height: UpcomingCard.rowHeight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [ink, Night.cardShade(ink)],
            ),
            borderRadius: BorderRadius.circular(13),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Stack(
              children: [
                if (elapsed > 0)
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: elapsed.clamp(0.0, 1.0),
                      child: ColoredBox(color: Night.ground.withValues(alpha: 0.22)),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              Clock.hm(ticket.startsAt),
                              style: const TextStyle(
                                fontFamily: Fonts.mono,
                                fontSize: 14,
                                height: 1,
                                letterSpacing: -0.4,
                                fontWeight: FontWeight.w700,
                                color: type,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              underway ? 'NOW' : _length(ticket.durationMinutes),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: TextStyle(
                                fontFamily: Fonts.mono,
                                fontSize: 9,
                                height: 1,
                                letterSpacing: 0.8,
                                fontWeight: FontWeight.w700,
                                color: quiet,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ticket.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: Fonts.body,
                                fontSize: 14.5,
                                height: 1.15,
                                fontWeight: FontWeight.w600,
                                fontVariations: [FontVariation('wght', 640)],
                                color: type,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: Fonts.body,
                                fontSize: 11.5,
                                height: 1.1,
                                fontWeight: FontWeight.w500,
                                fontVariations: const [FontVariation('wght', 500)],
                                color: quiet,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (mark != null) ...[
                        const SizedBox(width: 8),
                        SolarIcon(
                          mark.icon,
                          weight: SolarIconWeight.linear,
                          size: 18,
                          color: quiet,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _length(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '${rest}M';
  if (rest == 0) return '${hours}H';
  return '${hours}H${rest.toString().padLeft(2, '0')}';
}

class _Empty extends StatelessWidget {
  const _Empty({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Night.well,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        loading ? '…' : 'Nothing on the calendar this week. Tap to plan something.',
        style: const TextStyle(
          fontFamily: Fonts.body,
          fontSize: 13,
          height: 1.3,
          fontWeight: FontWeight.w500,
          fontVariations: [FontVariation('wght', 500)],
          color: HomePalette.mist,
        ),
      ),
    );
  }
}

const _eyebrow = TextStyle(
  fontFamily: Fonts.mono,
  fontSize: 11,
  height: 1,
  letterSpacing: 1.4,
  fontWeight: FontWeight.w700,
  color: HomePalette.mist,
);
