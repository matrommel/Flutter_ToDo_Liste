// Data Layer - Lokaler Teil des Cloud-Syncs (sqflite)
//
// Begriffe:
// - "Liste" = Top-Level-Kategorie mit cloud_sync = 1. Ihre uuid ist die
//   id der Liste in Supabase.
// - "dirty" = lokal geändert, noch nicht hochgeladen (sync_dirty = 1).
// - "Tombstone" = Löschmarker, damit Löschungen hochgeladen werden können.

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

class SyncLocalStore {
  final Future<Database> Function() _db;

  SyncLocalStore(this._db);

  // ---------------------------------------------------------------------------
  // Hilfen für Datasources (Löschen)
  // ---------------------------------------------------------------------------

  /// uuid der Cloud-Liste, zu der eine Kategorie gehört (oder null).
  static Future<String?> cloudListUuidOfCategory(
      DatabaseExecutor db, int categoryId) async {
    final rows = await db.rawQuery('''
      WITH RECURSIVE up(id, parent_category_id, uuid, cloud_sync) AS (
        SELECT id, parent_category_id, uuid, cloud_sync FROM categories WHERE id = ?
        UNION ALL
        SELECT c.id, c.parent_category_id, c.uuid, c.cloud_sync
        FROM categories c JOIN up ON c.id = up.parent_category_id
      )
      SELECT uuid FROM up WHERE parent_category_id IS NULL AND cloud_sync = 1
    ''', [categoryId]);
    return rows.isEmpty ? null : rows.first['uuid'] as String?;
  }

  /// Merkt eine Löschung vor, falls die Kategorie zu einer Cloud-Liste gehört.
  static Future<void> recordCategoryDeletion(
      DatabaseExecutor db, int categoryId, int nowMs) async {
    final listUuid = await cloudListUuidOfCategory(db, categoryId);
    if (listUuid == null) return;
    final row = (await db.query('categories',
            columns: ['uuid', 'parent_category_id'],
            where: 'id = ?',
            whereArgs: [categoryId]))
        .first;
    final isList = row['parent_category_id'] == null;
    await db.insert(
      'sync_tombstones',
      {
        'uuid': row['uuid'],
        'entity': isList ? 'list' : 'category',
        'deleted_at': nowMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Merkt eine Löschung vor, falls der Eintrag in einer Cloud-Liste liegt.
  static Future<void> recordItemDeletion(
      DatabaseExecutor db, int itemId, int nowMs) async {
    final rows = await db.query('todo_items',
        columns: ['uuid', 'category_id'], where: 'id = ?', whereArgs: [itemId]);
    if (rows.isEmpty) return;
    final listUuid =
        await cloudListUuidOfCategory(db, rows.first['category_id'] as int);
    if (listUuid == null) return;
    await db.insert(
      'sync_tombstones',
      {'uuid': rows.first['uuid'], 'entity': 'item', 'deleted_at': nowMs},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------------------------------------------------------------------
  // Opt-in pro Liste
  // ---------------------------------------------------------------------------

  Future<bool> isCloudList(int categoryId) async {
    final db = await _db();
    final rows = await db.query('categories',
        columns: ['cloud_sync'], where: 'id = ?', whereArgs: [categoryId]);
    return rows.isNotEmpty && rows.first['cloud_sync'] == 1;
  }

  /// Aktiviert den Sync für eine Top-Level-Kategorie und markiert alles
  /// darin zum Hochladen.
  Future<void> enableCloudList(int categoryId) async {
    final db = await _db();
    await db.transaction((txn) async {
      await txn.update('categories', {'cloud_sync': 1},
          where: 'id = ? AND parent_category_id IS NULL',
          whereArgs: [categoryId]);
      await txn.rawUpdate('''
        WITH RECURSIVE sub(id) AS (
          SELECT ? UNION ALL
          SELECT c.id FROM categories c JOIN sub ON c.parent_category_id = sub.id
        )
        UPDATE categories SET sync_dirty = 1 WHERE id IN (SELECT id FROM sub)
      ''', [categoryId]);
      await txn.rawUpdate('''
        WITH RECURSIVE sub(id) AS (
          SELECT ? UNION ALL
          SELECT c.id FROM categories c JOIN sub ON c.parent_category_id = sub.id
        )
        UPDATE todo_items SET sync_dirty = 1 WHERE category_id IN (SELECT id FROM sub)
      ''', [categoryId]);
    });
  }

  /// Beendet den Sync: lokal bleibt alles erhalten, in der Cloud wird die
  /// Liste gelöscht (beim nächsten Sync).
  Future<void> disableCloudList(int categoryId, int nowMs) async {
    final db = await _db();
    await db.transaction((txn) async {
      await recordCategoryDeletion(txn, categoryId, nowMs);
      await txn.update('categories', {'cloud_sync': 0},
          where: 'id = ?', whereArgs: [categoryId]);
    });
  }

  /// Nach dem Abmelden: Sync-Zustand vollständig zurücksetzen.
  Future<void> resetAll() async {
    final db = await _db();
    await db.transaction((txn) async {
      await txn.update('categories', {'cloud_sync': 0});
      await txn.delete('sync_tombstones');
      await txn.delete('sync_state');
    });
  }

  // ---------------------------------------------------------------------------
  // Push: was muss hoch?
  // ---------------------------------------------------------------------------

  static const _cloudTree = '''
    WITH RECURSIVE tree(id, list_uuid, parent_uuid, depth) AS (
      SELECT id, uuid, NULL, 0 FROM categories
        WHERE parent_category_id IS NULL AND cloud_sync = 1
      UNION ALL
      SELECT c.id, tree.list_uuid,
             CASE WHEN tree.depth = 0 THEN NULL
                  ELSE (SELECT uuid FROM categories WHERE id = tree.id) END,
             tree.depth + 1
      FROM categories c JOIN tree ON c.parent_category_id = tree.id
    )
  ''';

  Future<List<Map<String, dynamic>>> dirtyLists() async {
    final db = await _db();
    final rows = await db.query('categories',
        where: 'parent_category_id IS NULL AND cloud_sync = 1 AND sync_dirty = 1');
    return rows
        .map((r) => {
              'id': r['uuid'],
              'name': r['name'],
              'icon_code': r['icon_code'],
              'order_num': r['order_num'] ?? 0,
              'created_at': _iso(r['created_at'] as int),
              '_updated_at': r['updated_at'],
            })
        .toList();
  }

  /// Unterkategorien, Eltern vor Kindern sortiert.
  Future<List<Map<String, dynamic>>> dirtyCategories() async {
    final db = await _db();
    final rows = await db.rawQuery('''
      $_cloudTree
      SELECT c.*, tree.list_uuid, tree.parent_uuid, tree.depth FROM tree
      JOIN categories c ON c.id = tree.id
      WHERE tree.depth > 0 AND c.sync_dirty = 1
      ORDER BY tree.depth
    ''');
    return rows
        .map((r) => {
              'id': r['uuid'],
              'list_id': r['list_uuid'],
              'parent_id': r['parent_uuid'],
              'name': r['name'],
              'icon_code': r['icon_code'],
              'order_num': r['order_num'] ?? 0,
              'created_at': _iso(r['created_at'] as int),
              '_updated_at': r['updated_at'],
            })
        .toList();
  }

  Future<List<Map<String, dynamic>>> dirtyItems() async {
    final db = await _db();
    final rows = await db.rawQuery('''
      $_cloudTree
      SELECT i.*, tree.list_uuid, tree.depth,
             (SELECT uuid FROM categories WHERE id = tree.id) AS cat_uuid
      FROM todo_items i JOIN tree ON i.category_id = tree.id
      WHERE i.sync_dirty = 1
    ''');
    return rows.map((r) {
      final links = r['links'] as String?;
      return {
        'id': r['uuid'],
        'list_id': r['list_uuid'],
        'category_id': (r['depth'] as int) == 0 ? null : r['cat_uuid'],
        'title': r['title'],
        'count': r['count'] ?? 1,
        'order_num': r['order_num'] ?? 0,
        'original_order': r['original_order'],
        'is_completed': r['is_completed'] == 1,
        'created_at': _iso(r['created_at'] as int),
        'completed_at':
            r['completed_at'] == null ? null : _iso(r['completed_at'] as int),
        'description': r['description'],
        'links': links == null || links.isEmpty ? null : jsonDecode(links),
        '_updated_at': r['updated_at'],
      };
    }).toList();
  }

  Future<List<Map<String, Object?>>> tombstones() async {
    final db = await _db();
    return db.query('sync_tombstones', orderBy: 'deleted_at');
  }

  Future<void> removeTombstone(String uuid) async {
    final db = await _db();
    await db.delete('sync_tombstones', where: 'uuid = ?', whereArgs: [uuid]);
  }

  /// Setzt dirty zurück, aber nur wenn sich die Zeile seit dem Lesen nicht
  /// erneut geändert hat.
  Future<void> markClean(String table, String uuid, Object? updatedAt) async {
    final db = await _db();
    await db.update(table, {'sync_dirty': 0},
        where: 'uuid = ? AND updated_at IS ?', whereArgs: [uuid, updatedAt]);
  }

  // ---------------------------------------------------------------------------
  // Pull: Änderungen aus der Cloud übernehmen
  // ---------------------------------------------------------------------------

  Future<String?> getState(String key) async {
    final db = await _db();
    final rows =
        await db.query('sync_state', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setState(String key, String value) async {
    final db = await _db();
    await db.insert('sync_state', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, Object?>?> _byUuid(
      DatabaseExecutor db, String table, String uuid) async {
    final rows = await db.query(table, where: 'uuid = ?', whereArgs: [uuid]);
    return rows.isEmpty ? null : rows.first;
  }

  /// Übernimmt eine Liste. Gibt true zurück, wenn sich lokal etwas geändert hat.
  Future<bool> applyRemoteList(Map<String, dynamic> r) async {
    final db = await _db();
    final local = await _byUuid(db, 'categories', r['id'] as String);
    if (r['deleted_at'] != null) {
      // Nur löschen, wenn die Liste hier noch synchronisiert wird
      if (local == null || local['cloud_sync'] != 1) return false;
      await db.delete('categories', where: 'id = ?', whereArgs: [local['id']]);
      return true;
    }
    final values = {
      'name': r['name'],
      'icon_code': r['icon_code'],
      'order_num': r['order_num'] ?? 0,
      'updated_at': _ms(r['updated_at']),
      'sync_dirty': 0,
    };
    if (local == null) {
      await db.insert('categories', {
        ...values,
        'uuid': r['id'],
        'created_at': _ms(r['created_at']),
        'is_protected': 0,
        'parent_category_id': null,
        'cloud_sync': 1,
      });
      return true;
    }
    // Lokal abgeschaltete Liste oder ungespeicherte lokale Änderung: nicht überschreiben
    if (local['cloud_sync'] != 1 || local['sync_dirty'] == 1) return false;
    if (local['updated_at'] == values['updated_at']) return false; // schon aktuell
    await db.update('categories', values,
        where: 'id = ?', whereArgs: [local['id']]);
    return true;
  }

  /// Übernimmt eine Unterkategorie. Gibt null zurück, wenn die Eltern-Kategorie
  /// lokal (noch) fehlt; sonst ob sich lokal etwas geändert hat.
  Future<bool?> applyRemoteCategory(Map<String, dynamic> r) async {
    final db = await _db();
    final local = await _byUuid(db, 'categories', r['id'] as String);
    if (r['deleted_at'] != null) {
      if (local == null) return false;
      if (!await _isCloudListUuid(db, r['list_id'] as String)) return false;
      await db.delete('categories', where: 'id = ?', whereArgs: [local['id']]);
      return true;
    }
    final parent = await _byUuid(
        db, 'categories', (r['parent_id'] ?? r['list_id']) as String);
    if (parent == null) return null;
    if (!await _isCloudListUuid(db, r['list_id'] as String)) return false;
    final values = {
      'name': r['name'],
      'icon_code': r['icon_code'],
      'order_num': r['order_num'] ?? 0,
      'parent_category_id': parent['id'],
      'updated_at': _ms(r['updated_at']),
      'sync_dirty': 0,
    };
    if (local == null) {
      await db.insert('categories', {
        ...values,
        'uuid': r['id'],
        'created_at': _ms(r['created_at']),
        'is_protected': 0,
      });
      return true;
    }
    if (local['sync_dirty'] == 1) return false;
    if (local['updated_at'] == values['updated_at']) return false; // schon aktuell
    await db.update('categories', values,
        where: 'id = ?', whereArgs: [local['id']]);
    return true;
  }

  Future<bool> applyRemoteItem(Map<String, dynamic> r) async {
    final db = await _db();
    final local = await _byUuid(db, 'todo_items', r['id'] as String);
    if (r['deleted_at'] != null) {
      if (local == null) return false;
      if (!await _isCloudListUuid(db, r['list_id'] as String)) return false;
      await db.delete('todo_items', where: 'id = ?', whereArgs: [local['id']]);
      return true;
    }
    final category = await _byUuid(
        db, 'categories', (r['category_id'] ?? r['list_id']) as String);
    if (category == null) return false;
    if (!await _isCloudListUuid(db, r['list_id'] as String)) return false;
    final links = r['links'];
    final values = {
      'category_id': category['id'],
      'title': r['title'],
      'count': r['count'] ?? 1,
      'order_num': r['order_num'] ?? 0,
      'original_order': r['original_order'],
      'is_completed': r['is_completed'] == true ? 1 : 0,
      'completed_at': r['completed_at'] == null ? null : _ms(r['completed_at']),
      'description': r['description'],
      'links': links == null ? null : jsonEncode(links),
      'updated_at': _ms(r['updated_at']),
      'sync_dirty': 0,
    };
    if (local == null) {
      await db.insert('todo_items', {
        ...values,
        'uuid': r['id'],
        'created_at': _ms(r['created_at']),
      });
      return true;
    }
    if (local['sync_dirty'] == 1) return false;
    if (local['updated_at'] == values['updated_at']) return false; // schon aktuell
    await db.update('todo_items', values,
        where: 'id = ?', whereArgs: [local['id']]);
    return true;
  }

  Future<bool> _isCloudListUuid(DatabaseExecutor db, String uuid) async {
    final rows = await db.query('categories',
        columns: ['cloud_sync'],
        where: 'uuid = ? AND parent_category_id IS NULL',
        whereArgs: [uuid]);
    return rows.isNotEmpty && rows.first['cloud_sync'] == 1;
  }

  static String _iso(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

  static int _ms(Object? iso) =>
      DateTime.parse(iso as String).millisecondsSinceEpoch;
}
