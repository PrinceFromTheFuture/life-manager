// End to end: this phone's sync engine against the real Spindle API, started
// from services/api as a subprocess on a spare port. Skipped when Bun or the
// API source is not available (e.g. a Flutter-only CI runner).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shopping_list/apps/calendar/data/calendar_migrations.dart';
import 'package:shopping_list/apps/calendar/data/calendar_repository.dart';
import 'package:shopping_list/apps/calendar/data/models/block.dart';
import 'package:shopping_list/apps/groceries/data/groceries_migrations.dart';
import 'package:shopping_list/apps/gym/data/gym_migrations.dart';
import 'package:shopping_list/apps/receipts/data/expense_repository.dart';
import 'package:shopping_list/apps/receipts/data/models/expense.dart';
import 'package:shopping_list/apps/receipts/data/receipts_migrations.dart';
import 'package:shopping_list/core/db/database.dart';
import 'package:shopping_list/core/storage/image_store.dart';
import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_store.dart';
import 'package:shopping_list/sync/sync_service.dart';

const _admin = 'e2e-admin-token';
const _port = 18765;
const _origin = 'http://127.0.0.1:$_port';

String? _bun() {
  for (final candidate in [
    Platform.environment['BUN'],
    '${Platform.environment['HOME']}/.bun/bin/bun',
    '/opt/homebrew/bin/bun',
    '/usr/local/bin/bun',
  ]) {
    if (candidate != null && File(candidate).existsSync()) return candidate;
  }
  return null;
}

void main() {
  final apiEntry = p.normalize(p.join(Directory.current.path, '..', '..', 'services', 'api', 'src', 'index.ts'));
  final bun = _bun();
  final skip = bun == null || !File(apiEntry).existsSync() ? 'needs bun and services/api' : null;

  late Process server;
  late Directory dir;
  late AppDatabase database;
  late ExpenseRepository repo;
  late ImageStore images;
  late SyncApi api;

  Future<Map<String, dynamic>> adminGet(String path) async {
    final r = await http.get(Uri.parse('$_origin$path'), headers: {'Authorization': 'Bearer $_admin'});
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> serverRecords(String entity) async {
    final page = await adminGet('/v1/sync/pull?since=0&limit=2000');
    return (page['records'] as List)
        .cast<Map<String, dynamic>>()
        .where((r) => r['entity'] == entity)
        .toList();
  }

  setUpAll(() async {
    if (skip != null) return;
    sqfliteFfiInit();
    dir = await Directory.systemTemp.createTemp('sync_e2e');
    server = await Process.start(bun!, [apiEntry], environment: {
      'PORT': '$_port',
      'SPINDLE_DATA_DIR': p.join(dir.path, 'server'),
      'SPINDLE_ADMIN_TOKEN': _admin,
      'SPINDLE_SECRET_KEY': base64Encode(List.filled(32, 3)),
      'SPINDLE_PUBLIC_URL': _origin,
      'DESK_URL': 'http://127.0.0.1:9',
      'SPINDLE_DISABLE_WORKERS': '1',
    });
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    for (var i = 0; i < 50; i++) {
      try {
        final r = await http.get(Uri.parse('$_origin/health'));
        if (r.statusCode == 200) break;
      } on Object {
        // not up yet
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final pair = await http.post(Uri.parse('$_origin/v1/admin/pair'), headers: {'Authorization': 'Bearer $_admin'});
    final code = (jsonDecode(pair.body) as Map)['code'] as String;
    final token = await SyncApi.claim(_origin, code, deviceName: 'e2e');
    api = SyncApi(origin: _origin, token: token);
  });

  tearDownAll(() async {
    if (skip != null) return;
    server.kill();
    await server.exitCode;
    await dir.delete(recursive: true);
  });

  setUp(() async {
    if (skip != null) return;
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: p.join(dir.path, 'phone-${DateTime.now().microsecondsSinceEpoch}.db'),
      modules: [groceriesMigrations, receiptsMigrations, gymMigrations, calendarMigrations],
    );
    images = ImageStore(root: Directory(p.join(dir.path, 'docs')));
    repo = ExpenseRepository(database, images);
  });

  tearDown(() async {
    if (skip != null) return;
    await database.close();
  });

  test('a slip, its lookups and an event go up; a server slip comes down with its real date', () async {
    final engine = buildSyncEngine(database, images);
    final categories = await repo.categories();
    final methods = await repo.paymentMethods();
    final groceries = categories.firstWhere((c) => c.name == 'Groceries');

    final local = await repo.createWithoutReceipt(Expense(
      occurredAt: DateTime(2026, 12, 1, 9, 30),
      amountMinor: 4590,
      merchant: 'Rami Levy',
      categoryId: groceries.id,
      paymentMethodId: methods.first.id,
      receiptPath: '',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    await CalendarRepository(database).addBlock(Block(
      title: 'Dentist',
      startsAt: DateTime(2026, 12, 20, 9),
      durationMinutes: 45,
      createdAt: DateTime.now(),
    ));

    final first = await engine.run(api);
    expect(first.errors, isEmpty);
    expect(first.pushed, greaterThan(5));

    final expenses = await serverRecords('expense');
    final pushed = expenses.firstWhere((r) => (r['data'] as Map)['merchant'] == 'Rami Levy');
    final store = SyncStore(database.db);
    expect((pushed['data'] as Map)['categoryUid'], await store.uidFor('category', groceries.id));
    expect((pushed['data'] as Map)['amountMinor'], 4590);
    final events = await serverRecords('calendar_event');
    expect(events.single['data']['title'], 'Dentist');

    // A second run with nothing changed sends nothing.
    final quiet = await engine.run(api);
    expect(quiet.pushed, 0);

    // A slip created elsewhere (MCP, a bank import) with a Hebrew merchant and
    // a date in October lands on the phone with that date and a ledger line.
    final methodUid = await store.uidFor('payment_method', methods.first.id);
    final pushResponse = await http.post(
      Uri.parse('$_origin/v1/sync/push'),
      headers: {'Authorization': 'Bearer $_admin', 'Content-Type': 'application/json'},
      body: jsonEncode({
        'changes': [
          {
            'entity': 'expense',
            'uid': 'imp_test_1',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
            'data': {
              'occurredAt': DateTime(2026, 10, 14, 12).millisecondsSinceEpoch,
              'amountMinor': 12850,
              'merchant': 'רד אביב בע"מ',
              'paymentMethodUid': methodUid,
              'source': 'import',
              'isBusiness': false,
              'hasReceipt': false,
            },
          },
        ],
      }),
    );
    expect(pushResponse.statusCode, 200);

    final second = await engine.run(api);
    expect(second.errors, isEmpty);
    expect(second.applied, greaterThanOrEqualTo(1));
    final october = await repo.between(DateTime(2026, 10), DateTime(2026, 11));
    final arrived = october.single;
    expect(arrived.merchant, 'רד אביב בע"מ');
    expect(arrived.occurredAt, DateTime(2026, 10, 14, 12));
    expect(arrived.paymentMethodId, methods.first.id);
    final ledger = await database.db.rawQuery(
      "SELECT amount_minor FROM account_entries WHERE ref_table = 'expenses' AND ref_id = ?",
      [arrived.id],
    );
    expect(ledger.single['amount_minor'], -12850);

    // Applying it did not make it look locally changed.
    final third = await engine.run(api);
    expect(third.pushed, 0);

    // Deleting on the phone deletes on the server.
    await repo.delete(local.id!);
    await engine.run(api);
    final after = await serverRecords('expense');
    expect(after.firstWhere((r) => r['uid'] == pushed['uid'])['deleted'], isTrue);
  }, skip: skip);

  test('settings and calendars from the server are stored, not treated as slips', () async {
    final engine = buildSyncEngine(database, images);
    await http.post(
      Uri.parse('$_origin/v1/sync/push'),
      headers: {'Authorization': 'Bearer $_admin', 'Content-Type': 'application/json'},
      body: jsonEncode({
        'changes': [
          {
            'entity': 'calendar',
            'uid': 'gcal_abc',
            'updatedAt': 1,
            'data': {'summary': 'Work', 'accountEmail': 'me@work.test', 'accessRole': 'owner', 'primary': true},
          },
          {'entity': 'setting', 'uid': 'default_calendar', 'updatedAt': 1, 'data': {'value': 'gcal_abc'}},
        ],
      }),
    );
    await engine.run(api);
    final status = await readSyncStatus(database.db, _FixedCredentials(api));
    expect(status.calendars.single.summary, 'Work');
    expect(status.defaultCalendarUid, 'gcal_abc');
  }, skip: skip);
}

class _FixedCredentials implements SyncCredentials {
  _FixedCredentials(this._api);

  final SyncApi _api;

  @override
  Future<SyncApi?> api() async => _api;

  @override
  Future<String?> origin() async => _api.origin;

  @override
  Future<void> save({required String origin, required String token}) async {}

  @override
  Future<void> forget() async {}
}
