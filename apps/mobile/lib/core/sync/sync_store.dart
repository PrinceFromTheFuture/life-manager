import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:sqflite/sqflite.dart';

/// Stable fingerprint of a record body: SHA-1 of canonical JSON (sorted
/// keys, nulls dropped). Only ever compared with itself.
String fingerprint(Map<String, Object?> data) =>
    sha1.convert(utf8.encode(jsonEncode(_canonical(data)))).toString();

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return {
      for (final key in keys)
        if (value[key] != null) key: _canonical(value[key]),
    };
  }
  if (value is List) return value.map(_canonical).toList();
  if (value is double && value == value.roundToDouble() && value.abs() < 1e15) {
    return value.toInt();
  }
  return value;
}

final _random = Random.secure();

/// A new uid for a record this phone creates.
String newUid(String prefix) {
  const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
  final body = List.generate(20, (_) => alphabet[_random.nextInt(alphabet.length)]).join();
  return '${prefix}_$body';
}

class SyncLink {
  const SyncLink({
    required this.kind,
    required this.localId,
    required this.entity,
    required this.uid,
    this.hash,
  });

  final String kind;
  final int localId;
  final String entity;
  final String uid;
  final String? hash;
}

/// Reads and writes the sync engine's own tables.
class SyncStore {
  SyncStore(this.db);

  final DatabaseExecutor db;

  Future<Map<int, SyncLink>> linksFor(String kind) async {
    final rows = await db.query('sync_links', where: 'kind = ?', whereArgs: [kind]);
    return {
      for (final r in rows)
        r['local_id']! as int: SyncLink(
          kind: kind,
          localId: r['local_id']! as int,
          entity: r['entity']! as String,
          uid: r['uid']! as String,
          hash: r['hash'] as String?,
        ),
    };
  }

  Future<SyncLink?> linkByUid(String entity, String uid) async {
    final rows = await db.query(
      'sync_links',
      where: 'entity = ? AND uid = ?',
      whereArgs: [entity, uid],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return SyncLink(
      kind: r['kind']! as String,
      localId: r['local_id']! as int,
      entity: entity,
      uid: uid,
      hash: r['hash'] as String?,
    );
  }

  Future<String?> uidFor(String kind, int? localId) async {
    if (localId == null) return null;
    final rows = await db.query(
      'sync_links',
      columns: ['uid'],
      where: 'kind = ? AND local_id = ?',
      whereArgs: [kind, localId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['uid']! as String;
  }

  Future<int?> localIdFor(String entity, String? uid) async {
    if (uid == null) return null;
    final rows = await db.query(
      'sync_links',
      columns: ['local_id'],
      where: 'entity = ? AND uid = ?',
      whereArgs: [entity, uid],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['local_id']! as int;
  }

  Future<void> link({
    required String kind,
    required int localId,
    required String entity,
    required String uid,
    String? hash,
  }) =>
      db.insert(
        'sync_links',
        {'kind': kind, 'local_id': localId, 'entity': entity, 'uid': uid, 'hash': hash},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<void> setHash(String kind, int localId, String? hash) => db.update(
        'sync_links',
        {'hash': hash},
        where: 'kind = ? AND local_id = ?',
        whereArgs: [kind, localId],
      );

  Future<void> unlink(String kind, int localId) => db.delete(
        'sync_links',
        where: 'kind = ? AND local_id = ?',
        whereArgs: [kind, localId],
      );

  Future<String?> state(String key) async {
    final rows = await db.query('sync_state', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setState(String key, String? value) => db.insert(
        'sync_state',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<String?> setting(String key) async {
    final rows = await db.query('sync_settings', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String? value) async {
    if (value == null) {
      await db.delete('sync_settings', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await db.insert(
      'sync_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

/// A Google calendar, as listed by the server.
class SyncedCalendar {
  const SyncedCalendar({
    required this.uid,
    required this.summary,
    required this.accountEmail,
    required this.accessRole,
    this.color,
    this.isPrimary = false,
  });

  final String uid;
  final String summary;
  final String accountEmail;
  final String accessRole;
  final String? color;
  final bool isPrimary;

  bool get writable => accessRole == 'owner' || accessRole == 'writer';

  factory SyncedCalendar.fromRow(Map<String, Object?> r) => SyncedCalendar(
        uid: r['uid']! as String,
        summary: r['summary']! as String,
        accountEmail: r['account_email']! as String,
        accessRole: r['access_role']! as String,
        color: r['color'] as String?,
        isPrimary: (r['is_primary'] as int? ?? 0) == 1,
      );
}
