import 'package:flutter_test/flutter_test.dart';
import 'package:matzo/data/datasources/local/category_local_datasource.dart';
import 'package:matzo/data/datasources/local/database_helper.dart';
import 'package:matzo/data/datasources/local/sync_metadata.dart';
import 'package:matzo/data/datasources/local/todo_item_local_datasource.dart';
import 'package:matzo/data/models/category_model.dart';
import 'package:matzo/data/models/todo_item_model.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

Future<Database> _openFresh() {
  return databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseHelper.dbVersion,
      singleInstance: false,
      onConfigure: DatabaseHelper.onConfigure,
      onCreate: DatabaseHelper.createDB,
      onUpgrade: DatabaseHelper.onUpgrade,
    ),
  );
}

Future<Map<String, Object?>> _row(Database db, String table, int id) async {
  return (await db.query(table, where: 'id = ?', whereArgs: [id])).single;
}

void main() {
  sqfliteFfiInit();

  late Database db;
  late CategoryLocalDataSource categories;
  late TodoItemLocalDataSource items;
  var now = DateTime(2026, 1, 1, 12);

  setUp(() async {
    SyncMetadata.clock = () => now;
    db = await _openFresh();
    final helper = DatabaseHelper.withDatabase(db);
    categories = CategoryLocalDataSource(helper);
    items = TodoItemLocalDataSource(helper);
  });

  tearDown(() async {
    SyncMetadata.clock = DateTime.now;
    await db.close();
  });

  Future<int> addCategory() => categories.insertCategory(
      CategoryModel(name: 'Einkauf', createdAt: DateTime(2025, 1, 1)));

  Future<int> addItem(int categoryId) => items.insertItem(TodoItemModel(
      categoryId: categoryId, title: 'Milch', createdAt: DateTime(2025, 1, 1)));

  group('Insert', () {
    test('vergibt UUID und updated_at für Kategorie und Eintrag', () async {
      final catId = await addCategory();
      final itemId = await addItem(catId);

      for (final row in [
        await _row(db, 'categories', catId),
        await _row(db, 'todo_items', itemId),
      ]) {
        expect(row['uuid'], matches(_uuidPattern));
        expect(row['updated_at'], now.millisecondsSinceEpoch);
      }
    });

    test('UUIDs sind eindeutig', () async {
      final a = await addCategory();
      final b = await addCategory();
      expect((await _row(db, 'categories', a))['uuid'],
          isNot((await _row(db, 'categories', b))['uuid']));
    });
  });

  group('Update', () {
    test('Kategorie-Update setzt updated_at und behält UUID', () async {
      final id = await addCategory();
      final before = await _row(db, 'categories', id);

      now = now.add(const Duration(minutes: 5));
      final cat = await categories.getCategoryById(id);
      await categories.updateCategory(CategoryModel.fromEntity(cat!));
      await categories.updateCategoryProtection(id, true);

      final after = await _row(db, 'categories', id);
      expect(after['uuid'], before['uuid']);
      expect(after['updated_at'], now.millisecondsSinceEpoch);
    });

    test('Eintrags-Updates setzen updated_at und behalten UUID', () async {
      final catId = await addCategory();
      final id = await addItem(catId);
      final uuid = (await _row(db, 'todo_items', id))['uuid'];

      Future<void> expectTouched(Future<void> Function() change) async {
        now = now.add(const Duration(minutes: 1));
        await change();
        final row = await _row(db, 'todo_items', id);
        expect(row['uuid'], uuid);
        expect(row['updated_at'], now.millisecondsSinceEpoch);
      }

      await expectTouched(() async {
        final item = await items.getItemById(id);
        await items.updateItem(TodoItemModel.fromEntity(item!));
      });
      await expectTouched(() => items.toggleItemCompletion(id));
      await expectTouched(() => items.updateItemCount(id, 3));
      await expectTouched(() => items.updateItemOrder(id, 7));
    });
  });

  group('Migration v7 -> aktuell', () {
    test('bestehende Zeilen erhalten UUID und updated_at = created_at',
        () async {
      const path = inMemoryDatabasePath;
      // Schema v7 nachbauen (ohne uuid/updated_at)
      final old = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 7,
            singleInstance: false,
            onCreate: (db, _) async {
              await db.execute('''CREATE TABLE categories (
                id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
                created_at INTEGER NOT NULL, order_num INTEGER DEFAULT 0,
                icon_code INTEGER, is_protected INTEGER DEFAULT 0,
                parent_category_id INTEGER)''');
              await db.execute('''CREATE TABLE todo_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                category_id INTEGER NOT NULL, title TEXT NOT NULL,
                count INTEGER DEFAULT 1, order_num INTEGER DEFAULT 0,
                original_order INTEGER, is_completed INTEGER DEFAULT 0,
                created_at INTEGER NOT NULL, completed_at INTEGER,
                description TEXT, links TEXT)''');
            },
          ));
      await old.insert('categories', {'name': 'A', 'created_at': 100});
      await old.insert('categories', {'name': 'B', 'created_at': 200});
      await old.insert('todo_items',
          {'category_id': 1, 'title': 'x', 'created_at': 300});

      // Gleiche Verbindung auf aktuelle Version heben
      await DatabaseHelper.onUpgrade(old, 7, DatabaseHelper.dbVersion);

      final cats = await old.query('categories', orderBy: 'id');
      expect(cats.map((r) => r['updated_at']), [100, 200]);
      expect(cats.every((r) => _uuidPattern.hasMatch(r['uuid'] as String)),
          isTrue);
      expect(cats[0]['uuid'], isNot(cats[1]['uuid']));

      final item = (await old.query('todo_items')).single;
      expect(item['updated_at'], 300);
      expect(item['uuid'], matches(_uuidPattern));

      // Eindeutigkeits-Index existiert
      expect(
        () => old.update('categories', {'uuid': cats[0]['uuid']},
            where: 'id = ?', whereArgs: [cats[1]['id']]),
        throwsA(isA<DatabaseException>()),
      );
      // v9: Sync-Spalten und -Tabellen vorhanden
      expect((await old.query('categories')).first['cloud_sync'], 0);
      expect(await old.query('sync_tombstones'), isEmpty);
      expect(await old.query('sync_state'), isEmpty);
      await old.close();
    });
  });
}
