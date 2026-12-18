import 'package:flutter_test/flutter_test.dart';
import 'package:matzo/data/datasources/local/category_local_datasource.dart';
import 'package:matzo/data/datasources/local/database_helper.dart';
import 'package:matzo/data/datasources/local/todo_item_local_datasource.dart';
import 'package:matzo/data/datasources/remote/sync_remote_datasource.dart';
import 'package:matzo/data/models/category_model.dart';
import 'package:matzo/data/models/todo_item_model.dart';
import 'package:matzo/data/sync/sync_local_store.dart';
import 'package:matzo/data/sync/sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Einfacher Server-Ersatz: speichert Zeilen je Tabelle, setzt updated_at.
class FakeRemote implements ISyncRemoteDataSource {
  final tables = <SyncTable, Map<String, Map<String, dynamic>>>{
    for (final t in SyncTable.values) t: {},
  };
  var _tick = DateTime.utc(2026, 1, 1);
  final upserts = <SyncTable, List<String>>{};

  String _now() {
    _tick = _tick.add(const Duration(seconds: 1));
    return _tick.toIso8601String();
  }

  @override
  Future<void> upsert(SyncTable table, List<Map<String, dynamic>> rows) async {
    for (final r in rows) {
      if (table == SyncTable.categories && r['parent_id'] != null) {
        expect(tables[table]!.containsKey(r['parent_id']), isTrue,
            reason: 'Eltern-Kategorie muss vorher hochgeladen sein');
      }
      upserts.putIfAbsent(table, () => []).add(r['id'] as String);
      tables[table]![r['id'] as String] = {
        ...?tables[table]![r['id']],
        ...r,
        'updated_at': _now(),
        'deleted_at': null,
      };
    }
  }

  @override
  Future<void> markDeleted(SyncTable table, String id, DateTime deletedAt) async {
    final row = tables[table]![id];
    if (row == null) return;
    row['deleted_at'] = deletedAt.toUtc().toIso8601String();
    row['updated_at'] = _now();
  }

  @override
  Future<List<Map<String, dynamic>>> changedSince(
      SyncTable table, String? since) async {
    final rows = tables[table]!.values
        .where((r) =>
            since == null ||
            DateTime.parse(r['updated_at']).isAfter(DateTime.parse(since)))
        .map((r) => Map<String, dynamic>.from(r))
        .toList()
      ..sort((a, b) => (a['updated_at'] as String).compareTo(b['updated_at']));
    return rows;
  }
}

class Device {
  final Database db;
  final CategoryLocalDataSource categories;
  final TodoItemLocalDataSource items;
  final SyncLocalStore store;
  final SyncService sync;

  Device._(this.db, this.categories, this.items, this.store, this.sync);

  static Future<Device> open(FakeRemote remote) async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.dbVersion,
          singleInstance: false,
          onConfigure: DatabaseHelper.onConfigure,
          onCreate: DatabaseHelper.createDB,
        ));
    final helper = DatabaseHelper.withDatabase(db);
    final store = SyncLocalStore(() async => db);
    return Device._(
      db,
      CategoryLocalDataSource(helper),
      TodoItemLocalDataSource(helper),
      store,
      SyncService(local: store, remote: remote, isSignedIn: () => true),
    );
  }

  Future<int> addCategory(String name, {int? parent}) =>
      categories.insertCategory(CategoryModel(
          name: name, createdAt: DateTime(2025), parentCategoryId: parent));

  Future<int> addItem(int categoryId, String title) => items.insertItem(
      TodoItemModel(categoryId: categoryId, title: title, createdAt: DateTime(2025)));

  Future<Map<String, Object?>?> byTitle(String title) async {
    final r = await db.query('todo_items', where: 'title = ?', whereArgs: [title]);
    return r.isEmpty ? null : r.first;
  }

  Future<Map<String, Object?>?> categoryByName(String name) async {
    final r = await db.query('categories', where: 'name = ?', whereArgs: [name]);
    return r.isEmpty ? null : r.first;
  }
}

void main() {
  sqfliteFfiInit();

  late FakeRemote remote;
  late Device a;
  late Device b;

  setUp(() async {
    remote = FakeRemote();
    a = await Device.open(remote);
    b = await Device.open(remote);
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  /// Liste "Einkauf" > "Obst" > "Äpfel" mit Einträgen auf Gerät A, in Cloud.
  Future<int> seedCloudList() async {
    final list = await a.addCategory('Einkauf');
    final obst = await a.addCategory('Obst', parent: list);
    final aepfel = await a.addCategory('Äpfel', parent: obst);
    await a.addItem(list, 'Brot');
    await a.addItem(aepfel, 'Boskop');
    await a.store.enableCloudList(list);
    await a.sync.syncNow();
    return list;
  }

  test('nicht freigegebene Kategorien bleiben lokal', () async {
    final privat = await a.addCategory('Privat');
    await a.addItem(privat, 'Geheim');
    await a.sync.syncNow();
    expect(remote.tables.values.every((t) => t.isEmpty), isTrue);
  });

  test('Push: Liste, Unterkategorien und Einträge mit richtigen Bezügen', () async {
    await seedCloudList();

    final lists = remote.tables[SyncTable.lists]!.values.toList();
    expect(lists.single['name'], 'Einkauf');
    final listId = lists.single['id'];

    final cats = remote.tables[SyncTable.categories]!.values;
    final obst = cats.firstWhere((c) => c['name'] == 'Obst');
    final aepfel = cats.firstWhere((c) => c['name'] == 'Äpfel');
    expect(obst['list_id'], listId);
    expect(obst['parent_id'], isNull, reason: 'direkt unter der Liste');
    expect(aepfel['parent_id'], obst['id']);

    final items = remote.tables[SyncTable.items]!.values;
    expect(items.firstWhere((i) => i['title'] == 'Brot')['category_id'], isNull);
    expect(items.firstWhere((i) => i['title'] == 'Boskop')['category_id'],
        aepfel['id']);

    // Danach ist nichts mehr "dirty"
    expect(await a.store.dirtyLists(), isEmpty);
    expect(await a.store.dirtyCategories(), isEmpty);
    expect(await a.store.dirtyItems(), isEmpty);
  });

  test('Pull: zweites Gerät bekommt die komplette Liste', () async {
    await seedCloudList();
    final changes = <void>[];
    final sub = b.sync.remoteChanges.listen(changes.add);

    await b.sync.syncNow();
    await Future<void>.delayed(Duration.zero);

    final list = await b.categoryByName('Einkauf');
    expect(list!['cloud_sync'], 1);
    expect(list['parent_category_id'], isNull);
    final obst = await b.categoryByName('Obst');
    final aepfel = await b.categoryByName('Äpfel');
    expect(obst!['parent_category_id'], list['id']);
    expect(aepfel!['parent_category_id'], obst['id']);
    expect((await b.byTitle('Brot'))!['category_id'], list['id']);
    expect((await b.byTitle('Boskop'))!['category_id'], aepfel['id']);
    expect(changes, isNotEmpty);
    await sub.cancel();
  });

  test('Änderungen und Löschungen gehen in beide Richtungen', () async {
    await seedCloudList();
    await b.sync.syncNow();

    // B hakt ab
    await b.items.toggleItemCompletion((await b.byTitle('Brot'))!['id'] as int);
    await b.sync.syncNow();
    await a.sync.syncNow();
    expect((await a.byTitle('Brot'))!['is_completed'], 1);

    // A löscht einen Eintrag
    await a.items.deleteItem((await a.byTitle('Boskop'))!['id'] as int);
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect(await b.byTitle('Boskop'), isNull);
    expect(await a.store.tombstones(), isEmpty);
  });

  test('ungespeicherte lokale Änderung wird beim Pull nicht überschrieben', () async {
    await seedCloudList();
    await b.sync.syncNow();

    // A ändert in der Cloud
    final brotA = await a.items.getItemById((await a.byTitle('Brot'))!['id'] as int);
    await a.items.updateItem(TodoItemModel.fromEntity(brotA!.copyWith(count: 5)));
    await a.sync.syncNow();

    // B ändert lokal, hat noch nicht hochgeladen → B gewinnt beim nächsten Push
    final idB = (await b.byTitle('Brot'))!['id'] as int;
    await b.items.updateItemCount(idB, 9);
    await b.sync.syncNow();
    expect((await b.byTitle('Brot'))!['count'], 9);

    await a.sync.syncNow();
    expect((await a.byTitle('Brot'))!['count'], 9);
  });

  test('Aus der Cloud entfernen: lokal bleibt, andere Geräte löschen', () async {
    final listA = await seedCloudList();
    await b.sync.syncNow();

    await a.store.disableCloudList(listA, DateTime(2026).millisecondsSinceEpoch);
    await a.sync.syncNow();
    await b.sync.syncNow();

    expect(remote.tables[SyncTable.lists]!.values.single['deleted_at'], isNotNull);
    expect(await a.categoryByName('Einkauf'), isNotNull);
    expect(await a.byTitle('Brot'), isNotNull);
    expect(await b.categoryByName('Einkauf'), isNull);
    expect(await b.byTitle('Brot'), isNull, reason: 'Kaskade lokal');
  });

  test('Abmelden setzt Sync-Zustand zurück, Daten bleiben', () async {
    final listA = await seedCloudList();
    await a.store.resetAll();
    expect(await a.store.isCloudList(listA), isFalse);
    expect(await a.byTitle('Brot'), isNotNull);
    expect(await a.store.getState('pull_lists'), isNull);
  });
}
