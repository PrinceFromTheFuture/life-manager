import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/apps/calendar/data/sync/calendar_sync.dart';
import 'package:shopping_list/apps/receipts/data/expense_repository.dart';
import 'package:shopping_list/apps/receipts/data/sync/receipts_sync.dart';
import 'package:shopping_list/core/db/database.dart';
import 'package:shopping_list/core/settings/api_keys.dart';
import 'package:shopping_list/core/storage/image_store.dart';
import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_engine.dart';
import 'package:shopping_list/core/sync/sync_store.dart';

/// Where this phone syncs to, and with what token. Both live in the Android
/// Keystore-backed secure storage, never in the database or a backup file
/// someone might share.
class SyncCredentials {
  const SyncCredentials(this._keys);

  final ApiKeyStore _keys;

  static const originKey = 'spindle_sync_origin';
  static const tokenKey = 'spindle_sync_token';
  static const defaultOrigin = 'https://spindle.kantara.co.il';

  Future<SyncApi?> api() async {
    final origin = await _keys.readNamed(originKey);
    final token = await _keys.readNamed(tokenKey);
    if (origin == null || token == null) return null;
    return SyncApi(origin: origin, token: token);
  }

  Future<String?> origin() => _keys.readNamed(originKey);

  Future<void> save({required String origin, required String token}) async {
    await _keys.writeNamed(originKey, SyncApi.normalizeOrigin(origin));
    await _keys.writeNamed(tokenKey, token);
  }

  Future<void> forget() async {
    await _keys.writeNamed(tokenKey, '');
  }

  static SyncCredentials standard() => const SyncCredentials(ApiKeyStore(FlutterSecureStorage()));
}

/// The engine for this build: every app's adapters, plus the sinks for what
/// only the server owns (the calendar list and shared settings).
SyncEngine buildSyncEngine(AppDatabase database, ImageStore images) {
  final db = database.db;
  final repo = ExpenseRepository(database, images);
  return SyncEngine(
    db: db,
    adapters: [
      ...receiptsSyncAdapters(db, repo, images),
      ...calendarSyncAdapters(db),
    ],
    sinks: [_calendarSink(db), _settingSink],
  );
}

RecordSink _calendarSink(Database db) => (record, store) async {
      if (record.entity != 'calendar') return false;
      if (record.deleted) {
        await db.delete('sync_calendars', where: 'uid = ?', whereArgs: [record.uid]);
        return true;
      }
      final d = record.data;
      await db.insert(
        'sync_calendars',
        {
          'uid': record.uid,
          'summary': d['summary'] ?? '(calendar)',
          'account_email': d['accountEmail'] ?? '',
          'color': d['color'],
          'access_role': d['accessRole'] ?? 'reader',
          'is_primary': d['primary'] == true ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return true;
    };

Future<bool> _settingSink(RemoteRecord record, SyncStore store) async {
  if (record.entity != 'setting') return false;
  await store.setSetting(
    record.uid,
    record.deleted ? null : jsonEncode(record.data['value']),
  );
  return true;
}

/// Shared settings keys (mirror packages/contracts).
const defaultCalendarSetting = 'default_calendar';

/// Status the settings screen shows.
class SyncStatus {
  const SyncStatus({
    required this.paired,
    this.origin,
    this.lastSyncAt,
    this.lastError,
    this.calendars = const [],
    this.defaultCalendarUid,
  });

  final bool paired;
  final String? origin;
  final DateTime? lastSyncAt;
  final String? lastError;
  final List<SyncedCalendar> calendars;
  final String? defaultCalendarUid;
}

Future<SyncStatus> readSyncStatus(Database db, SyncCredentials credentials) async {
  final store = SyncStore(db);
  final api = await credentials.api();
  final last = int.tryParse(await store.state(SyncEngine.lastSyncKey) ?? '');
  final calendars = (await db.query('sync_calendars', orderBy: 'account_email, is_primary DESC, summary'))
      .map(SyncedCalendar.fromRow)
      .toList();
  final rawDefault = await store.setting(defaultCalendarSetting);
  return SyncStatus(
    paired: api != null,
    origin: await credentials.origin(),
    lastSyncAt: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last),
    lastError: await store.state(SyncEngine.lastErrorKey),
    calendars: calendars,
    defaultCalendarUid: rawDefault == null ? null : jsonDecode(rawDefault) as String?,
  );
}

/// Changes the default calendar here and on the server at once.
Future<void> setDefaultCalendar(Database db, SyncApi api, String uid) async {
  await api.push([
    {
      'entity': 'setting',
      'uid': defaultCalendarSetting,
      'data': {'value': uid},
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    },
  ]);
  await SyncStore(db).setSetting(defaultCalendarSetting, jsonEncode(uid));
}

/// The server uid of a local expense, once it has synced.
Future<String?> expenseUid(Database db, int expenseId) => SyncStore(db).uidFor('expense', expenseId);
