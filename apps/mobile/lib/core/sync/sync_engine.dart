import 'dart:async';

import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_store.dart';

/// One local row as the server should see it.
class LocalRow {
  const LocalRow(this.localId, this.data);

  final int localId;
  final Map<String, Object?> data;
}

/// A record pulled from the server.
class RemoteRecord {
  const RemoteRecord({
    required this.entity,
    required this.uid,
    required this.data,
    required this.deleted,
    required this.updatedAt,
    required this.origin,
  });

  final String entity;
  final String uid;
  final Map<String, Object?> data;
  final bool deleted;
  final int updatedAt;
  final String origin;

  factory RemoteRecord.fromJson(Map<String, dynamic> json) => RemoteRecord(
        entity: json['entity'] as String,
        uid: json['uid'] as String,
        data: (json['data'] as Map?)?.cast<String, Object?>() ?? const {},
        deleted: json['deleted'] == true,
        updatedAt: (json['updatedAt'] as num).toInt(),
        origin: json['origin'] as String? ?? 'server',
      );
}

/// Teaches the engine one local table.
///
/// Snapshots are read straight from SQL so they are cheap and stable; writes
/// go through the app's own repositories, so a slip that arrives from the
/// server posts its ledger line and feed entry exactly like one typed in.
abstract class SyncAdapter {
  /// Local table key, unique per adapter ('expense', 'calendar_block').
  String get kind;

  /// The server's entity name.
  String get entity;

  /// Prefix for uids this phone mints.
  String get uidPrefix => kind.substring(0, 3);

  /// Whether a pulled record belongs to this adapter (several adapters can
  /// share one entity, e.g. calendar blocks and routines).
  bool owns(RemoteRecord record) => record.entity == entity;

  /// Whether this adapter sends local changes up. Down-only adapters (e.g.
  /// transfers) return false.
  bool get pushes => true;

  /// Every local row (or just [onlyId]), in the server's shape. Foreign keys
  /// become uids via [links].
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId});

  /// The body as this adapter would snapshot it, from a remote body. Used to
  /// tell an echo of our own push from a real change.
  Map<String, Object?> canonical(Map<String, Object?> remote);

  /// Runs before a row is pushed (e.g. upload its photo first).
  Future<void> beforePush(int localId, String uid, SyncApi api) async {}

  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api);
  /// Applies a remote change to an existing row. Returns a replacement local
  /// id when the change had to be made by re-creating the row.
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api);
  Future<void> delete(int localId);
}

/// Something the engine does with a record no adapter owns (settings,
/// calendar list).
typedef RecordSink = Future<bool> Function(RemoteRecord record, SyncStore store);

class SyncReport {
  SyncReport({this.pushed = 0, this.pulled = 0, this.applied = 0, this.errors = const []});

  int pushed;
  int pulled;
  int applied;
  List<String> errors;

  @override
  String toString() => 'pushed $pushed, pulled $pulled, applied $applied'
      '${errors.isEmpty ? '' : ', ${errors.length} problems'}';
}

/// Push local changes, then pull the server's.
///
/// Pushing first means the server has the phone's latest before the pull, so
/// the pull is the merged truth. Anything that fails is simply tried again on
/// the next run: a row stays "changed" until the server has acknowledged it,
/// which is what makes a dropped connection harmless.
class SyncEngine {
  SyncEngine({required this.db, required this.adapters, this.sinks = const []});

  final Database db;
  final List<SyncAdapter> adapters;
  final List<RecordSink> sinks;

  static const cursorKey = 'cursor';
  static const lastSyncKey = 'last_sync_at';
  static const lastErrorKey = 'last_error';

  static Completer<SyncReport>? _running;

  /// Runs once at a time per process; a second caller waits for the first.
  Future<SyncReport> run(SyncApi api) {
    final current = _running;
    if (current != null) return current.future;
    final completer = Completer<SyncReport>();
    _running = completer;
    _run(api).then(completer.complete, onError: completer.completeError).whenComplete(() => _running = null);
    return completer.future;
  }

  /// The app and the background job run in different isolates with their
  /// own connections; a lease in the database keeps them from syncing at once.
  static const leaseKey = 'lease_until';
  static const _lease = Duration(minutes: 3);

  Future<bool> _takeLease(SyncStore store) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.transaction((txn) async {
      final rows = await txn.query('sync_state', columns: ['value'], where: 'key = ?', whereArgs: [leaseKey]);
      final until = rows.isEmpty ? null : int.tryParse('${rows.first['value']}');
      if (until != null && until > now) return false;
      await txn.insert(
        'sync_state',
        {'key': leaseKey, 'value': '${now + _lease.inMilliseconds}'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return true;
    });
  }

  Future<SyncReport> _run(SyncApi api) async {
    final store = SyncStore(db);
    final report = SyncReport(errors: []);
    if (!await _takeLease(store)) return report; // the other isolate is syncing
    try {
      await _push(api, store, report);
      await _pull(api, store, report);
      await store.setState(lastSyncKey, '${DateTime.now().millisecondsSinceEpoch}');
      await store.setState(lastErrorKey, report.errors.isEmpty ? null : report.errors.take(3).join('\n'));
    } on Object catch (error) {
      await store.setState(lastErrorKey, '$error');
      rethrow;
    } finally {
      await store.setState(leaseKey, null);
    }
    return report;
  }

  Future<void> _push(SyncApi api, SyncStore store, SyncReport report) async {
    final changes = <Map<String, Object?>>[];
    final pending = <(SyncAdapter, int, String?)>[]; // adapter, localId, new hash (null = deleted)
    final now = DateTime.now().millisecondsSinceEpoch;

    for (final adapter in adapters.where((a) => a.pushes)) {
      final links = await store.linksFor(adapter.kind);
      final rows = await adapter.snapshot(store);
      final seen = <int>{};
      for (final row in rows) {
        seen.add(row.localId);
        final hash = fingerprint(row.data);
        var link = links[row.localId];
        if (link == null) {
          final uid = newUid(adapter.uidPrefix);
          await store.link(kind: adapter.kind, localId: row.localId, entity: adapter.entity, uid: uid);
          link = SyncLink(kind: adapter.kind, localId: row.localId, entity: adapter.entity, uid: uid);
        }
        if (link.hash == hash) continue;
        try {
          await adapter.beforePush(row.localId, link.uid, api);
        } on Object catch (error) {
          report.errors.add('${adapter.kind} ${row.localId}: $error');
        }
        changes.add({'entity': adapter.entity, 'uid': link.uid, 'data': row.data, 'updatedAt': now});
        pending.add((adapter, row.localId, hash));
      }
      for (final gone in links.values.where((l) => !seen.contains(l.localId))) {
        changes.add({'entity': adapter.entity, 'uid': gone.uid, 'deleted': true, 'updatedAt': now});
        pending.add((adapter, gone.localId, null));
      }
    }

    const batch = 400;
    for (var i = 0; i < changes.length; i += batch) {
      final end = (i + batch).clamp(0, changes.length);
      final result = await api.push(changes.sublist(i, end));
      final rejected = {
        for (final r in (result['rejected'] as List? ?? const []))
          '${(r as Map)['entity']}/${r['uid']}': '${r['error']}',
      };
      for (var j = i; j < end; j++) {
        final (adapter, localId, hash) = pending[j];
        final key = '${changes[j]['entity']}/${changes[j]['uid']}';
        if (rejected.containsKey(key)) {
          report.errors.add('$key rejected: ${rejected[key]}');
          continue;
        }
        // Stale pushes are acknowledged too: the server's newer copy arrives
        // in the pull and overwrites the row.
        if (hash == null) {
          await store.unlink(adapter.kind, localId);
        } else {
          await store.setHash(adapter.kind, localId, hash);
        }
      }
      report.pushed += end - i;
    }
  }

  Future<void> _pull(SyncApi api, SyncStore store, SyncReport report) async {
    var cursor = int.tryParse(await store.state(cursorKey) ?? '') ?? 0;
    while (true) {
      final page = await api.pull(cursor);
      final records = (page['records'] as List).cast<Map<String, dynamic>>().map(RemoteRecord.fromJson).toList();
      for (final record in records) {
        report.pulled++;
        try {
          if (await _apply(record, store, api)) report.applied++;
        } on Object catch (error) {
          report.errors.add('${record.entity}/${record.uid}: $error');
        }
      }
      cursor = (page['cursor'] as num).toInt();
      await store.setState(cursorKey, '$cursor');
      if (page['more'] != true) break;
    }
  }

  Future<bool> _apply(RemoteRecord record, SyncStore store, SyncApi api) async {
    for (final sink in sinks) {
      if (await sink(record, store)) return true;
    }

    final link = await store.linkByUid(record.entity, record.uid);
    final adapter = link != null
        ? adapters.firstWhere((a) => a.kind == link.kind, orElse: () => _none)
        : adapters.firstWhere((a) => a.owns(record), orElse: () => _none);
    if (identical(adapter, _none)) return false;

    if (record.deleted) {
      if (link == null) return false;
      await adapter.delete(link.localId);
      await store.unlink(link.kind, link.localId);
      return true;
    }

    // An adapter can refuse a record it no longer owns (e.g. an event that
    // became part of a routine): drop the local copy.
    if (link != null && !adapter.owns(record)) {
      await adapter.delete(link.localId);
      await store.unlink(link.kind, link.localId);
      return true;
    }

    final hash = fingerprint(adapter.canonical(record.data));
    if (link != null) {
      if (link.hash == hash) return false; // our own change, echoed back
      final replacement = await adapter.update(link.localId, record, store, api);
      var localId = link.localId;
      if (replacement != null && replacement != link.localId) {
        await store.unlink(adapter.kind, link.localId);
        await store.link(kind: adapter.kind, localId: replacement, entity: record.entity, uid: record.uid);
        localId = replacement;
      }
      await store.setHash(adapter.kind, localId, await _hashOf(adapter, store, localId) ?? hash);
      return true;
    }

    final localId = await adapter.insert(record, store, api);
    if (localId == null) return false;
    await store.link(kind: adapter.kind, localId: localId, entity: record.entity, uid: record.uid);
    await store.setHash(adapter.kind, localId, await _hashOf(adapter, store, localId) ?? hash);
    return true;
  }

  /// What the row hashes to now, as the next push will see it, so applying a
  /// remote change never bounces straight back as a local one.
  Future<String?> _hashOf(SyncAdapter adapter, SyncStore store, int localId) async {
    final rows = await adapter.snapshot(store, onlyId: localId);
    return rows.isEmpty ? null : fingerprint(rows.first.data);
  }
}

final SyncAdapter _none = _NoAdapter();

class _NoAdapter extends SyncAdapter {
  @override
  String get kind => '';
  @override
  String get entity => '';
  @override
  bool owns(RemoteRecord record) => false;
  @override
  Map<String, Object?> canonical(Map<String, Object?> remote) => remote;
  @override
  Future<void> delete(int localId) async {}
  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async => null;
  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async => const [];
  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async => null;
}
