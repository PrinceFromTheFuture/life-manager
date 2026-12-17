import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/apps/receipts/data/expense_repository.dart';
import 'package:shopping_list/apps/receipts/data/models/expense.dart';
import 'package:shopping_list/apps/receipts/data/models/income.dart';
import 'package:shopping_list/core/storage/image_store.dart';
import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_engine.dart';
import 'package:shopping_list/core/sync/sync_store.dart';

// The money side of sync: categories, accounts, payment methods, slips,
// income, and (server to phone only) transfers.
//
// Lookups are written with plain SQL: nothing hangs off them. Slips and income
// go through ExpenseRepository, so a slip that arrives from the server posts
// its ledger line and feed row exactly as one typed in would.

int? _int(Object? v) => v is num ? v.toInt() : null;
double? _double(Object? v) => v is num ? v.toDouble() : null;
String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

DateTime? _time(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

String _where(String column, int? onlyId) => onlyId == null ? '' : 'WHERE $column = $onlyId';

/// Every adapter for this app, in dependency order (parents first).
List<SyncAdapter> receiptsSyncAdapters(Database db, ExpenseRepository repo, ImageStore images) => [
      CategorySync(db),
      AccountSync(db, repo),
      PaymentMethodSync(db),
      ExpenseSync(db, repo, images),
      IncomeSync(db, repo),
      TransferSync(db, repo),
    ];

// ------------------------------------------------------------- categories

class CategorySync extends SyncAdapter {
  CategorySync(this.db);

  final Database db;

  @override
  String get kind => 'category';
  @override
  String get entity => 'category';

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'name': _str(r['name']),
        'sort': _int(r['sort']) ?? 0,
        'ink': _str(r['ink']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final rows = await db.rawQuery('SELECT id, name, sort, ink FROM expense_categories ${_where('id', onlyId)}');
    return [for (final r in rows) LocalRow(r['id']! as int, canonical(r))];
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    final name = data['name'] as String?;
    if (name == null) return null;
    // A category of the same name that is not synced yet is the same thing.
    final same = await db.rawQuery(
      'SELECT id FROM expense_categories WHERE name = ? AND id NOT IN '
      "(SELECT local_id FROM sync_links WHERE kind = 'category')",
      [name],
    );
    if (same.isNotEmpty) {
      final id = same.first['id']! as int;
      await update(id, record, links, api);
      return id;
    }
    return db.insert('expense_categories', {
      'name': await _freeName(name),
      'sort': data['sort'],
      'ink': data['ink'] ?? 'ledger',
    });
  }

  Future<String> _freeName(String name, {int? except}) async {
    var candidate = name;
    for (var i = 2; ; i++) {
      final clash = await db.rawQuery(
        'SELECT 1 FROM expense_categories WHERE name = ? AND id != ?',
        [candidate, except ?? -1],
      );
      if (clash.isEmpty) return candidate;
      candidate = '$name ($i)';
    }
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    await db.update(
      'expense_categories',
      {
        if (data['name'] != null) 'name': await _freeName(data['name']! as String, except: localId),
        'sort': data['sort'],
        if (data['ink'] != null) 'ink': data['ink'],
      },
      where: 'id = ?',
      whereArgs: [localId],
    );
    return null;
  }

  @override
  Future<void> delete(int localId) =>
      db.delete('expense_categories', where: 'id = ?', whereArgs: [localId]);
}

// --------------------------------------------------------------- accounts

class AccountSync extends SyncAdapter {
  AccountSync(this.db, this.repo);

  final Database db;
  final ExpenseRepository repo;

  @override
  String get kind => 'account';
  @override
  String get entity => 'account';

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'name': _str(r['name']),
        'kind': _str(r['kind']) ?? 'other',
        'last4': _str(r['last4']),
        'sort': _int(r['sort']) ?? 0,
        'openingMinor': _int(r['openingMinor'] ?? r['opening_minor']) ?? 0,
        'openedAt': _int(r['openedAt'] ?? r['opened_at']),
        'archivedAt': _int(r['archivedAt'] ?? r['archived_at']),
        'mark': _str(r['mark']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final rows = await db.rawQuery(
      'SELECT id, name, kind, last4, sort, opening_minor, opened_at, archived_at, mark FROM accounts ${_where('id', onlyId)}',
    );
    return [for (final r in rows) LocalRow(r['id']! as int, canonical(r))];
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    final name = data['name'] as String?;
    if (name == null) return null;
    final same = await db.rawQuery(
      "SELECT id FROM accounts WHERE name = ? AND id NOT IN (SELECT local_id FROM sync_links WHERE kind = 'account')",
      [name],
    );
    final int id;
    if (same.isNotEmpty) {
      id = same.first['id']! as int;
    } else {
      // addAccount also gives the account its default payment method; the
      // server's copy of that method links to it rather than duplicating it.
      final created = await repo.addAccount(
        name,
        kind: data['kind'] as String? ?? 'other',
        last4: data['last4'] as String?,
        mark: data['mark'] as String?,
      );
      id = created.id!;
    }
    await update(id, record, links, api);
    return id;
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    final current = await db.query('accounts', where: 'id = ?', whereArgs: [localId], limit: 1);
    if (current.isEmpty) return null;
    await db.update(
      'accounts',
      {
        if (data['name'] != null) 'name': data['name'],
        'kind': data['kind'],
        'last4': data['last4'],
        'sort': data['sort'],
        'opened_at': data['openedAt'],
        'archived_at': data['archivedAt'],
        if (data['mark'] != null) 'mark': data['mark'],
      },
      where: 'id = ?',
      whereArgs: [localId],
    );
    final opening = data['openingMinor'] as int? ?? 0;
    if ((current.first['opening_minor'] as int? ?? 0) != opening) {
      // Through the repository: the opening balance is a ledger line.
      await repo.setOpeningBalance(localId, opening);
    }
    return null;
  }

  @override
  Future<void> delete(int localId) async {
    // Archived rather than deleted when anything was ever charged to it.
    final used = await repo.accountUsage(localId);
    if (used > 0) {
      await repo.archiveAccount(localId);
    } else {
      await repo.deleteAccount(localId);
    }
  }
}

// --------------------------------------------------------- payment methods

class PaymentMethodSync extends SyncAdapter {
  PaymentMethodSync(this.db);

  final Database db;

  @override
  String get kind => 'payment_method';
  @override
  String get entity => 'payment_method';
  @override
  String get uidPrefix => 'pm';

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'accountUid': _str(r['accountUid']),
        'name': _str(r['name']),
        'settlement': _str(r['settlement']) ?? 'direct',
        'statementDay': _int(r['statementDay'] ?? r['statement_day']),
        'creditLimitMinor': _int(r['creditLimitMinor'] ?? r['credit_limit_minor']),
        'last4': _str(r['last4']),
        'sort': _int(r['sort']) ?? 0,
        'archivedAt': _int(r['archivedAt'] ?? r['archived_at']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final accounts = await links.linksFor('account');
    final rows = await db.rawQuery(
      'SELECT id, account_id, name, settlement, statement_day, credit_limit_minor, last4, sort, archived_at '
      'FROM payment_methods ${_where('id', onlyId)}',
    );
    final out = <LocalRow>[];
    for (final r in rows) {
      final accountUid = accounts[r['account_id']! as int]?.uid;
      if (accountUid == null) continue; // its account syncs first
      out.add(LocalRow(r['id']! as int, canonical({...r, 'accountUid': accountUid})));
    }
    return out;
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    final accountId = await links.localIdFor('account', data['accountUid'] as String?);
    if (accountId == null || data['name'] == null) return null;
    final same = await db.rawQuery(
      'SELECT id FROM payment_methods WHERE account_id = ? AND name = ? AND id NOT IN '
      "(SELECT local_id FROM sync_links WHERE kind = 'payment_method')",
      [accountId, data['name']],
    );
    if (same.isNotEmpty) {
      final id = same.first['id']! as int;
      await update(id, record, links, api);
      return id;
    }
    return db.insert('payment_methods', {
      ..._columns(data),
      'account_id': accountId,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Map<String, Object?> _columns(Map<String, Object?> data) => {
        'name': data['name'],
        'settlement': data['settlement'],
        'statement_day': data['statementDay'],
        'credit_limit_minor': data['creditLimitMinor'],
        'last4': data['last4'],
        'sort': data['sort'],
        'archived_at': data['archivedAt'],
      };

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final data = canonical(record.data);
    final accountId = await links.localIdFor('account', data['accountUid'] as String?);
    await db.update(
      'payment_methods',
      {..._columns(data), if (accountId != null) 'account_id': accountId},
      where: 'id = ?',
      whereArgs: [localId],
    );
    return null;
  }

  @override
  Future<void> delete(int localId) => db.update(
        'payment_methods',
        {'archived_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [localId],
      );
}

// ------------------------------------------------------------------ slips

class ExpenseSync extends SyncAdapter {
  ExpenseSync(this.db, this.repo, this.images);

  final Database db;
  final ExpenseRepository repo;
  final ImageStore images;

  @override
  String get kind => 'expense';
  @override
  String get entity => 'expense';

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) {
    final source = _str(r['source']);
    return {
      'occurredAt': _int(r['occurredAt']),
      'amountMinor': _int(r['amountMinor']),
      'currency': _str(r['currency']) ?? 'ILS',
      'merchant': _str(r['merchant']),
      'description': _str(r['description']),
      'categoryUid': _str(r['categoryUid']),
      'paymentMethodUid': _str(r['paymentMethodUid']),
      'accountUid': _str(r['accountUid']),
      'installments': _int(r['installments']) ?? 1,
      'interestBp': _int(r['interestBp']) ?? 0,
      'locationLabel': _str(r['locationLabel']),
      'latitude': _double(r['latitude']),
      'longitude': _double(r['longitude']),
      'isBusiness': r['isBusiness'] == true,
      // The phone stores only these two; imports and MCP slips are typed data.
      'source': source == 'scanned' ? 'scanned' : 'manual',
      'hasReceipt': r['hasReceipt'] == true,
      'transmittedAt': _int(r['transmittedAt']),
    };
  }

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final categories = await links.linksFor('category');
    final methods = await links.linksFor('payment_method');
    final accounts = await links.linksFor('account');
    final rows = await db.rawQuery('SELECT * FROM expenses ${_where('id', onlyId)}');
    return [
      for (final r in rows)
        LocalRow(
          r['id']! as int,
          canonical({
            'occurredAt': r['occurred_at'],
            'amountMinor': r['amount_minor'],
            'currency': r['currency'],
            'merchant': r['merchant'],
            'description': r['description'],
            'categoryUid': categories[r['category_id']]?.uid,
            'paymentMethodUid': methods[r['payment_method_id']]?.uid,
            'accountUid': accounts[r['account_id']]?.uid,
            'installments': r['installments'],
            'interestBp': r['interest_bp'],
            'locationLabel': r['location_label'],
            'latitude': r['latitude'],
            'longitude': r['longitude'],
            'isBusiness': (r['is_business'] as int? ?? 0) == 1,
            'source': r['source'],
            'hasReceipt': (r['receipt_path'] as String? ?? '').isNotEmpty,
            'transmittedAt': r['transmitted_at'],
          }),
        ),
    ];
  }

  /// Uploads the slip's photo before the slip itself, once per photo.
  @override
  Future<void> beforePush(int localId, String uid, SyncApi api) async {
    final rows = await db.query('expenses', columns: ['receipt_path'], where: 'id = ?', whereArgs: [localId]);
    final path = rows.isEmpty ? '' : (rows.first['receipt_path'] as String? ?? '');
    if (path.isEmpty) return;
    final done = await db.query('sync_receipts', where: 'expense_id = ?', whereArgs: [localId]);
    if (done.isNotEmpty && done.first['receipt_path'] == path) return;
    final file = await images.resolve(path);
    if (!file.existsSync()) return;
    await api.uploadReceipt(uid, file);
    await db.insert(
      'sync_receipts',
      {'expense_id': localId, 'receipt_path': path, 'uploaded_at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Expense> _fromRemote(RemoteRecord record, SyncStore links, {Expense? base}) async {
    final d = canonical(record.data);
    final now = DateTime.now();
    final methodId = await links.localIdFor('payment_method', d['paymentMethodUid'] as String?);
    return Expense(
      id: base?.id,
      occurredAt: _time(d['occurredAt']) ?? now,
      amountMinor: d['amountMinor'] as int? ?? 0,
      currency: d['currency']! as String,
      merchant: d['merchant'] as String?,
      description: d['description'] as String?,
      categoryId: await links.localIdFor('category', d['categoryUid'] as String?),
      paymentMethodId: methodId,
      accountId: await links.localIdFor('account', d['accountUid'] as String?),
      installments: d['installments']! as int,
      interestBp: d['interestBp']! as int,
      recurringRuleId: base?.recurringRuleId,
      locationLabel: d['locationLabel'] as String?,
      latitude: d['latitude'] as double?,
      longitude: d['longitude'] as double?,
      receiptPath: base?.receiptPath ?? '',
      source: d['source'] == 'scanned' ? ExpenseSource.scanned : ExpenseSource.manual,
      ocrRaw: base?.ocrRaw,
      ocrModel: base?.ocrModel,
      isBusiness: d['isBusiness']! as bool,
      transmittedAt: _time(d['transmittedAt']) ?? base?.transmittedAt,
      createdAt: base?.createdAt ?? now,
      updatedAt: now,
    );
  }

  Future<String?> _download(String uid, SyncApi api) async {
    final bytes = await api.downloadReceipt(uid);
    if (bytes == null) return null;
    final dir = await getTemporaryDirectory();
    final ext = SyncApi.mimeFor('', bytes) == 'image/png' ? 'png' : 'jpg';
    final file = File(p.join(dir.path, 'sync-$uid.$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> _markUploaded(int id) async {
    final row = await db.query('expenses', columns: ['receipt_path'], where: 'id = ?', whereArgs: [id]);
    final path = row.isEmpty ? '' : (row.first['receipt_path'] as String? ?? '');
    if (path.isEmpty) return;
    await db.insert(
      'sync_receipts',
      {'expense_id': id, 'receipt_path': path, 'uploaded_at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    var saved = await repo.createWithoutReceipt(await _fromRemote(record, links));
    if (record.data['hasReceipt'] == true) {
      final path = await _download(record.uid, api);
      if (path != null) {
        await repo.update(saved, receiptSourcePath: path);
        await File(path).delete().catchError((Object _) => File(path));
        await _markUploaded(saved.id!);
      }
    }
    final sent = _time(record.data['transmittedAt']);
    if (sent != null) await repo.markTransmitted([saved.id!], at: sent);
    saved = (await repo.byId(saved.id!)) ?? saved;
    return saved.id;
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    final current = await repo.byId(localId);
    if (current == null) return null;
    final next = await _fromRemote(record, links, base: current);
    String? newPhoto;
    if (record.data['hasReceipt'] == true && current.receiptPath.isEmpty) {
      newPhoto = await _download(record.uid, api);
    }
    await repo.update(next, receiptSourcePath: newPhoto);
    if (newPhoto != null) {
      await File(newPhoto).delete().catchError((Object _) => File(newPhoto!));
      await _markUploaded(localId);
    }
    final sent = _time(record.data['transmittedAt']);
    if (sent != null && current.transmittedAt == null) {
      await repo.markTransmitted([localId], at: sent);
    }
    return null;
  }

  @override
  Future<void> delete(int localId) async {
    await repo.delete(localId);
    await db.delete('sync_receipts', where: 'expense_id = ?', whereArgs: [localId]);
  }
}

// ----------------------------------------------------------------- income

class IncomeSync extends SyncAdapter {
  IncomeSync(this.db, this.repo);

  final Database db;
  final ExpenseRepository repo;

  @override
  String get kind => 'income';
  @override
  String get entity => 'income';

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'occurredAt': _int(r['occurredAt']),
        'amountMinor': _int(r['amountMinor']),
        'sourceName': _str(r['sourceName']),
        'accountUid': _str(r['accountUid']),
        'note': _str(r['note']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async {
    final accounts = await links.linksFor('account');
    final rows = await db.rawQuery(
      'SELECT id, occurred_at, amount_minor, source_name, account_id, note FROM incomes ${_where('id', onlyId)}',
    );
    return [
      for (final r in rows)
        LocalRow(
          r['id']! as int,
          canonical({
            'occurredAt': r['occurred_at'],
            'amountMinor': r['amount_minor'],
            'sourceName': r['source_name'],
            'accountUid': accounts[r['account_id']]?.uid,
            'note': r['note'],
          }),
        ),
    ];
  }

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final d = canonical(record.data);
    if (d['amountMinor'] == null || d['sourceName'] == null) return null;
    final saved = await repo.addIncome(
      Income(
        occurredAt: _time(d['occurredAt']) ?? DateTime.now(),
        amountMinor: d['amountMinor']! as int,
        sourceName: d['sourceName']! as String,
        accountId: await links.localIdFor('account', d['accountUid'] as String?),
        note: d['note'] as String?,
        createdAt: DateTime.now(),
      ),
    );
    return saved.id;
  }

  /// Income is append-only in the ledger, so an edit is a reversal and a new
  /// line: delete and re-add, and tell the engine the new id.
  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async {
    await repo.deleteIncome(localId);
    return insert(record, links, api);
  }

  @override
  Future<void> delete(int localId) => repo.deleteIncome(localId);
}

// -------------------------------------------------------------- transfers

/// Server to phone only: a Bit-to-bank move from a bank import becomes the
/// same two ledger lines the Transfer sheet would write.
class TransferSync extends SyncAdapter {
  TransferSync(this.db, this.repo);

  final Database db;
  final ExpenseRepository repo;

  @override
  String get kind => 'transfer';
  @override
  String get entity => 'transfer';
  @override
  bool get pushes => false;

  @override
  Map<String, Object?> canonical(Map<String, Object?> r) => {
        'occurredAt': _int(r['occurredAt']),
        'amountMinor': _int(r['amountMinor']),
        'fromAccountUid': _str(r['fromAccountUid']),
        'toAccountUid': _str(r['toAccountUid']),
        'note': _str(r['note']),
      };

  @override
  Future<List<LocalRow>> snapshot(SyncStore links, {int? onlyId}) async => const [];

  @override
  Future<int?> insert(RemoteRecord record, SyncStore links, SyncApi api) async {
    final d = canonical(record.data);
    final from = await links.localIdFor('account', d['fromAccountUid'] as String?);
    final to = await links.localIdFor('account', d['toAccountUid'] as String?);
    final amount = d['amountMinor'] as int?;
    if (from == null || to == null || amount == null || from == to) return null;
    await repo.transfer(
      fromAccountId: from,
      toAccountId: to,
      amountMinor: amount,
      occurredAt: _time(d['occurredAt']) ?? DateTime.now(),
      note: d['note'] as String?,
    );
    // The link points at the line the transfer wrote last; it only needs to
    // be unique, so the same transfer is never written twice.
    final row = await db.rawQuery('SELECT MAX(id) AS id FROM account_entries');
    return row.first['id'] as int?;
  }

  @override
  Future<int?> update(int localId, RemoteRecord record, SyncStore links, SyncApi api) async => null;

  @override
  Future<void> delete(int localId) async {}
}
