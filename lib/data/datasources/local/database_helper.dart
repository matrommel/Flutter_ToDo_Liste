// Data Layer - SQLite Datenbank Helper

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:uuid/uuid.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();

  /// Aktuelle Schema-Version der lokalen Datenbank.
  static const int dbVersion = 9;

  Database? _database;

  DatabaseHelper._init();

  /// Nur für Tests: Helper mit bereits geöffneter Datenbank (z. B. In-Memory).
  @visibleForTesting
  DatabaseHelper.withDatabase(Database db) : _database = db;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('todo_app.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'Die Web-Version wird derzeit nicht unterstützt. '
        'Bitte verwenden Sie die Mobile- oder Desktop-Version der App.'
      );
    }

    // Mobile/Desktop: Verwende sqflite
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: dbVersion,
      onCreate: createDB,
      onUpgrade: onUpgrade,
      onConfigure: onConfigure,
    );
  }

  // Foreign Keys aktivieren (nur für Mobile/Desktop)
  static Future<void> onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  static Future<void> createDB(Database db, int version) async {
    // Kategorien Tabelle
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        order_num INTEGER DEFAULT 0,
        icon_code INTEGER,
        is_protected INTEGER DEFAULT 0,
        parent_category_id INTEGER,
        uuid TEXT,
        updated_at INTEGER,
        cloud_sync INTEGER DEFAULT 0,
        sync_dirty INTEGER DEFAULT 0,
        FOREIGN KEY (parent_category_id) REFERENCES categories (id) ON DELETE CASCADE
      )
    ''');

    // Todo Items Tabelle
    await db.execute('''
      CREATE TABLE todo_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        count INTEGER DEFAULT 1,
        order_num INTEGER DEFAULT 0,
        original_order INTEGER,
        is_completed INTEGER DEFAULT 0,
        created_at INTEGER NOT NULL,
        completed_at INTEGER,
        description TEXT,
        links TEXT,
        uuid TEXT,
        updated_at INTEGER,
        sync_dirty INTEGER DEFAULT 0,
        FOREIGN KEY (category_id) REFERENCES categories (id) ON DELETE CASCADE
      )
    ''');

    // Indizes für bessere Performance
    await db.execute('''
      CREATE INDEX idx_todo_items_category_id ON todo_items(category_id)
    ''');

    await db.execute('''
      CREATE INDEX idx_todo_items_is_completed ON todo_items(is_completed)
    ''');

    await _createUuidIndexes(db);
    await _createSyncTables(db);
  }

  static Future<void> onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE categories ADD COLUMN icon_code INTEGER');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE todo_items ADD COLUMN order_num INTEGER DEFAULT 0');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE categories ADD COLUMN is_protected INTEGER DEFAULT 0');
    }
    if (oldVersion < 5) {
      // Neue Spalten für Beschreibung und Links
      await db.execute('ALTER TABLE todo_items ADD COLUMN description TEXT');
      await db.execute('ALTER TABLE todo_items ADD COLUMN links TEXT'); // JSON Array als String
    }
    if (oldVersion < 6) {
      // Neue Spalte für Verschachtelung von Kategorien
      await db.execute('ALTER TABLE categories ADD COLUMN parent_category_id INTEGER');
      // Index für bessere Performance bei Hierarchie-Abfragen
      await db.execute('CREATE INDEX idx_categories_parent_id ON categories(parent_category_id)');
    }
    if (oldVersion < 7) {
      // Neue Spalte für ursprüngliche Position vor dem Abhaken
      await db.execute('ALTER TABLE todo_items ADD COLUMN original_order INTEGER');
    }
    if (oldVersion < 8) {
      // Vorbereitung Cloud-Sync: global eindeutige ID + Änderungszeitpunkt
      for (final table in ['categories', 'todo_items']) {
        await db.execute('ALTER TABLE $table ADD COLUMN uuid TEXT');
        await db.execute('ALTER TABLE $table ADD COLUMN updated_at INTEGER');
        await _backfillSyncColumns(db, table);
      }
      await _createUuidIndexes(db);
    }
    if (oldVersion < 9) {
      // Cloud-Sync: Opt-in pro Top-Level-Kategorie + Änderungsmarker
      await db.execute('ALTER TABLE categories ADD COLUMN cloud_sync INTEGER DEFAULT 0');
      await db.execute('ALTER TABLE categories ADD COLUMN sync_dirty INTEGER DEFAULT 0');
      await db.execute('ALTER TABLE todo_items ADD COLUMN sync_dirty INTEGER DEFAULT 0');
      await _createSyncTables(db);
    }
  }

  /// Löschmarker (für Sync) und Sync-Status (z. B. Pull-Zeitstempel).
  static Future<void> _createSyncTables(Database db) async {
    await db.execute('''
      CREATE TABLE sync_tombstones (
        uuid TEXT PRIMARY KEY,
        entity TEXT NOT NULL,
        deleted_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE sync_state (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  /// Vergibt bestehenden Zeilen eine UUID; updated_at startet mit created_at.
  static Future<void> _backfillSyncColumns(Database db, String table) async {
    const uuid = Uuid();
    final rows = await db.query(table, columns: ['id', 'created_at']);
    final batch = db.batch();
    for (final row in rows) {
      batch.update(
        table,
        {'uuid': uuid.v4(), 'updated_at': row['created_at']},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> _createUuidIndexes(Database db) async {
    await db.execute(
        'CREATE UNIQUE INDEX idx_categories_uuid ON categories(uuid)');
    await db.execute(
        'CREATE UNIQUE INDEX idx_todo_items_uuid ON todo_items(uuid)');
  }

  Future close() async {
    final db = await instance.database;
    await db.close();
  }
}
