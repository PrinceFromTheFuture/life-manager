import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/core/providers.dart';
import 'package:shopping_list/core/sync/sync_store.dart';
import 'package:shopping_list/sync/sync_service.dart';

/// Google calendars an event can be put in, and the default. Read straight
/// from the local copy the last sync left, so the event form works offline
/// and never starts a sync of its own.
final syncedCalendarsProvider =
    FutureProvider<({List<SyncedCalendar> writable, String? defaultUid})>((ref) async {
  final db = ref.watch(databaseProvider).db;
  try {
    final rows = await db.query('sync_calendars', orderBy: 'account_email, is_primary DESC, summary');
    final raw = await SyncStore(db).setting(defaultCalendarSetting);
    return (
      writable: rows.map(SyncedCalendar.fromRow).where((c) => c.writable).toList(),
      defaultUid: raw == null ? null : jsonDecode(raw) as String?,
    );
  } on Object {
    return (writable: const <SyncedCalendar>[], defaultUid: null);
  }
});
