import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/apps/calendar/data/expand/weekdays.dart';
import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_engine.dart';
import 'package:shopping_list/core/sync/sync_store.dart';

// The calendar side of sync.
//
// A one-off block is one Google event. A routine (series) made in Spindle is
// one recurring Google event; its instances come back flagged and are skipped
// because the phone already draws the routine itself. Recurring events born in
// Google arrive already expanded, one block per instance, so everything the
// phone does not own is a plain block.

int? _int(Object? v) => v is num ? v.toInt() : null;
String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

List<int>? _leads(Object? stored) {
  if (stored == null) return null;
  if (stored is List) return stored.whereType<num>().map((n) => n.toInt()).toList()..sort();
  if (stored is String) {
    if (stored.trim().isEmpty) return const [];
    return stored.split(',').map((s) => int.tryParse(s.trim())).whereType<int>().toList()..sort();
  }
  return null;
}

String? _encodeLeads(List<int>? leads) => leads?.join(',');

String _where(String column, int? onlyId) => onlyId == null ? '' : 'AND $column = $onlyId';

List<SyncAdapter> calendarSyncAdapters(Database db) => [
      CalendarBlockSync(db),
      CalendarSeriesSync(db),
    ];

class CalendarBlockSync extends SyncAdapter {
  CalendarBlockSync(this.db);

  final Database db;

  @override
  String get kind => 'calendar_block';
  @override
  String get entity => 'calendar_event';
  @override
  String get uidPrefix => 'evt';

  @override
  bool owns(RemoteRecord record) {
    if (record.entity != entity) return false;
    if (record.data['instanceOfSpindleSeries'] == true) return false;
    final recurrence = record.data['recurrence'];
    return recurrence is! List || recurrence.isEmpty;
  }

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'calendarUid': _str(r['calendarUid']),
        'title': _str(r['title']) ?? '(no title)',
        'note': _str(r['note']),
        'location': _str(r['location']),
        'startsAt': _int(r['startsAt']),
        'endsAt': _int(r['endsAt']),
        'allDay': r['allDay'] == true,
        'reminders': _leads(r['reminders']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final rows = await db.rawQuery('''
      SELECT b.id, b.title, b.starts_at, b.duration_minutes, b.note, b.reminders,
             b.calendar_uid, b.location_text, b.all_day, l.title AS place
      FROM calendar_blocks b
      LEFT JOIN calendar_locations l ON l.id = b.location_id
      WHERE 1 = 1 ${_where('b.id', onlyId)}
    ''');
    return [
      for (final r in rows)
        LocalRow(
          r['id']! as int,
          canonical({
            'calendarUid': r['calendar_uid'],
            'title': r['title'],
            'note': r['note'],
            'location': r['place'] ?? r['location_text'],
            'startsAt': r['starts_at'],
            'endsAt': (r['starts_at']! as int) + (r['duration_minutes']! as int) * 60000,
            'allDay': (r['all_day'] as int? ?? 0) == 1,
            'reminders': r['reminders'],
          }),
        ),
    ];
  }

  Map<String, Object?> _columns(Map<String, Object?> d) {
    final starts = d['startsAt'] as int? ?? DateTime.now().millisecondsSinceEpoch;
    final ends = d['endsAt'] as int? ?? starts;
    return {
      'title': d['title'],
      'starts_at': starts,
      'duration_minutes': ((ends - starts) / 60000).round().clamp(0, 60 * 24 * 366),
      'note': d['note'],
      'calendar_uid': d['calendarUid'],
      'all_day': d['allDay'] == true ? 1 : 0,
      'reminders': _encodeLeads(d['reminders'] as List<int>?),
    };
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final d = canonical(record.data);
    if (d['startsAt'] == null) return null;
    return db.insert('calendar_blocks', {
      ..._columns(d),
      'location_text': d['location'],
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final d = canonical(record.data);
    final current = await db.rawQuery(
      'SELECT l.title AS place FROM calendar_blocks b LEFT JOIN calendar_locations l ON l.id = b.location_id WHERE b.id = ?',
      [localId],
    );
    final place = current.isEmpty ? null : current.first['place'] as String?;
    await db.update(
      'calendar_blocks',
      {
        ..._columns(d),
        // A saved Place stays linked while its name still matches; a changed
        // place from Google becomes free text.
        if (place == null || place != d['location']) ...{'location_text': d['location'], 'location_id': null},
      },
      where: 'id = ?',
      whereArgs: [localId],
    );
    return null;
  }

  @override
  Future<void> delete(int localId) => db.delete('calendar_blocks', where: 'id = ?', whereArgs: [localId]);
}

/// A routine as one recurring Google event.
class CalendarSeriesSync extends SyncAdapter {
  CalendarSeriesSync(this.db);

  final Database db;

  @override
  String get kind => 'calendar_series';
  @override
  String get entity => 'calendar_event';
  @override
  String get uidPrefix => 'rtn';

  /// Only routines a phone made. A recurring event born elsewhere arrives as
  /// expanded instances, which are blocks.
  @override
  bool owns(RemoteRecord record) =>
      record.entity == entity &&
      record.data['deviceSeries'] == true &&
      record.data['recurrence'] is List &&
      (record.data['recurrence']! as List).isNotEmpty;

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'calendarUid': _str(r['calendarUid']),
        'title': _str(r['title']) ?? '(no title)',
        'location': _str(r['location']),
        'startsAt': _int(r['startsAt']),
        'endsAt': _int(r['endsAt']),
        'allDay': false,
        'recurrence': (r['recurrence'] as List?)?.map((e) => '$e').toList(),
        'reminders': _leads(r['reminders']),
        'deviceSeries': true,
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final rows = await db.rawQuery('''
      SELECT s.*, l.title AS place FROM calendar_series s
      LEFT JOIN calendar_locations l ON l.id = s.location_id
      WHERE s.active = 1 ${_where('s.id', onlyId)}
    ''');
    final out = <LocalRow>[];
    for (final r in rows) {
      final id = r['id']! as int;
      final skips = await db.query(
        'calendar_overrides',
        columns: ['original_start'],
        where: "series_id = ? AND kind = 'skip'",
        whereArgs: [id],
        orderBy: 'original_start',
      );
      final startsOn = DateTime.fromMillisecondsSinceEpoch(r['starts_on']! as int);
      final first = DateTime(startsOn.year, startsOn.month, startsOn.day)
          .add(Duration(minutes: r['start_minutes']! as int));
      out.add(LocalRow(
        id,
        canonical({
          'calendarUid': r['calendar_uid'],
          'title': r['title'],
          'location': r['place'] ?? r['location_text'],
          'startsAt': first.millisecondsSinceEpoch,
          'endsAt': first.add(Duration(minutes: r['duration_minutes']! as int)).millisecondsSinceEpoch,
          'recurrence': [
            rrule(
              freq: r['freq']! as String,
              interval: r['interval'] as int? ?? 1,
              weekdays: r['weekdays'] as int? ?? 0,
              monthDay: r['month_day'] as int? ?? 1,
              endsOn: r['ends_on'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['ends_on']! as int),
            ),
            for (final s in skips)
              exdate(DateTime.fromMillisecondsSinceEpoch(s['original_start']! as int)),
          ],
          'reminders': r['reminders'],
        }),
      ));
    }
    return out;
  }

  static const _days = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// RFC 5545 local date-time, as used with TZID.
  static String _local(DateTime t) =>
      '${t.year}${_two(t.month)}${_two(t.day)}T${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';

  static String rrule({
    required String freq,
    required int interval,
    required int weekdays,
    required int monthDay,
    DateTime? endsOn,
  }) {
    final parts = <String>['FREQ=${freq.toUpperCase()}'];
    if (interval > 1) parts.add('INTERVAL=$interval');
    if (freq == 'weekly' && weekdays != 0) {
      parts.add('BYDAY=${[for (var i = 0; i < 7; i++) if (weekdays & Weekdays.bits[i] != 0) _days[i]].join(',')}');
    }
    if (freq == 'monthly') parts.add('BYMONTHDAY=$monthDay');
    if (endsOn != null) {
      final last = DateTime(endsOn.year, endsOn.month, endsOn.day, 23, 59, 59).toUtc();
      parts.add('UNTIL=${_local(last)}Z');
    }
    return 'RRULE:${parts.join(';')}';
  }

  static String exdate(DateTime occurrence) => 'EXDATE;TZID=Asia/Jerusalem:${_local(occurrence)}';

  /// Reads back the subset of RRULE that [rrule] writes.
  static Map<String, Object?>? parse(List<String> recurrence) {
    final line = recurrence.firstWhere((l) => l.startsWith('RRULE:'), orElse: () => '');
    if (line.isEmpty) return null;
    final fields = {
      for (final part in line.substring(6).split(';'))
        if (part.contains('=')) part.split('=')[0]: part.split('=')[1],
    };
    final freq = (fields['FREQ'] ?? '').toLowerCase();
    if (!['daily', 'weekly', 'monthly'].contains(freq)) return null;
    var weekdays = 0;
    for (final day in (fields['BYDAY'] ?? '').split(',')) {
      final i = _days.indexOf(day.replaceAll(RegExp('[^A-Z]'), ''));
      if (i >= 0) weekdays |= Weekdays.bits[i];
    }
    DateTime? until;
    final u = fields['UNTIL'];
    if (u != null && u.length >= 8) {
      until = DateTime(int.parse(u.substring(0, 4)), int.parse(u.substring(4, 6)), int.parse(u.substring(6, 8)));
    }
    return {
      'freq': freq,
      'interval': int.tryParse(fields['INTERVAL'] ?? '') ?? 1,
      'weekdays': weekdays,
      'month_day': int.tryParse(fields['BYMONTHDAY'] ?? '') ?? 1,
      'ends_on': until?.millisecondsSinceEpoch,
    };
  }

  Map<String, Object?>? _columns(Map<String, Object?> d) {
    final rule = parse((d['recurrence'] as List?)?.cast<String>() ?? const []);
    final starts = d['startsAt'] as int?;
    if (rule == null || starts == null) return null;
    final first = DateTime.fromMillisecondsSinceEpoch(starts);
    final ends = d['endsAt'] as int? ?? starts;
    final day = DateTime(first.year, first.month, first.day);
    return {
      ...rule,
      'title': d['title'],
      'start_minutes': first.hour * 60 + first.minute,
      'duration_minutes': ((ends - starts) / 60000).round(),
      'starts_on': day.millisecondsSinceEpoch,
      'calendar_uid': d['calendarUid'],
      'location_text': d['location'],
      'reminders': _encodeLeads(d['reminders'] as List<int>?),
      'active': 1,
    };
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final columns = _columns(canonical(record.data));
    if (columns == null) return null;
    return db.insert('calendar_series', {...columns, 'created_at': DateTime.now().millisecondsSinceEpoch});
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final columns = _columns(canonical(record.data));
    if (columns == null) return null;
    // Keep a saved Place if its name is unchanged.
    final current = await db.rawQuery(
      'SELECT l.title AS place FROM calendar_series s LEFT JOIN calendar_locations l ON l.id = s.location_id WHERE s.id = ?',
      [localId],
    );
    final place = current.isEmpty ? null : current.first['place'] as String?;
    if (place != null && place == columns['location_text']) columns.remove('location_text');
    await db.update('calendar_series', columns, where: 'id = ?', whereArgs: [localId]);
    return null;
  }

  @override
  Future<void> delete(int localId) =>
      db.update('calendar_series', {'active': 0}, where: 'id = ?', whereArgs: [localId]);
}
