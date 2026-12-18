// Data Layer - Cloud-Sync: lädt lokale Änderungen hoch und holt fremde ab.
//
// Ablauf pro Durchlauf:
// 1. Push: Löschmarker, dann Listen, Unterkategorien, Einträge (dirty)
// 2. Pull: alles mit updated_at > letztem Stand, in derselben Reihenfolge
// Konflikte: Eine lokale, noch nicht hochgeladene Änderung gewinnt; sonst
// gilt der Stand aus der Cloud (zuletzt hochgeladen gewinnt).

import 'dart:async';

import 'package:matzo/data/datasources/local/sync_metadata.dart';
import 'package:matzo/data/datasources/remote/sync_remote_datasource.dart';
import 'package:matzo/data/sync/sync_local_store.dart';

class SyncResult {
  final int pushed;
  final int pulled;
  const SyncResult(this.pushed, this.pulled);
}

class SyncService {
  final SyncLocalStore local;
  final ISyncRemoteDataSource remote;

  /// true, wenn ein Nutzer angemeldet ist.
  final bool Function() isSignedIn;

  static const pullOverlap = Duration(minutes: 5);

  final _changes = StreamController<void>.broadcast();
  Future<SyncResult>? _running;

  SyncService({
    required this.local,
    required this.remote,
    required this.isSignedIn,
  });

  /// Feuert, wenn der Pull lokale Daten geändert hat (UI neu laden).
  Stream<void> get remoteChanges => _changes.stream;

  /// Startet einen Sync; läuft schon einer, wird dessen Ergebnis geliefert.
  Future<SyncResult> syncNow() {
    if (!isSignedIn()) return Future.value(const SyncResult(0, 0));
    return _running ??= _sync().whenComplete(() => _running = null);
  }

  Future<SyncResult> _sync() async {
    final pushed = await _push();
    final pulled = await _pull();
    if (pulled > 0) _changes.add(null);
    await local.setState(
        'last_sync', SyncMetadata.clock().toUtc().toIso8601String());
    return SyncResult(pushed, pulled);
  }

  Future<int> _push() async {
    var count = 0;

    for (final t in await local.tombstones()) {
      final table = switch (t['entity']) {
        'list' => SyncTable.lists,
        'category' => SyncTable.categories,
        _ => SyncTable.items,
      };
      await remote.markDeleted(table, t['uuid'] as String,
          DateTime.fromMillisecondsSinceEpoch(t['deleted_at'] as int));
      await local.removeTombstone(t['uuid'] as String);
      count++;
    }

    Future<void> pushRows(SyncTable table, String localTable,
        List<Map<String, dynamic>> rows) async {
      if (rows.isEmpty) return;
      final payload = rows
          .map((r) => Map<String, dynamic>.from(r)..remove('_updated_at'))
          .toList();
      await remote.upsert(table, payload);
      for (final r in rows) {
        await local.markClean(localTable, r['id'] as String, r['_updated_at']);
      }
      count += rows.length;
    }

    await pushRows(SyncTable.lists, 'categories', await local.dirtyLists());
    // Eltern vor Kindern (sortiert nach Tiefe), wegen Fremdschlüsseln
    final categories = await local.dirtyCategories();
    if (categories.isNotEmpty) {
      await pushRows(SyncTable.categories, 'categories', categories);
    }
    await pushRows(SyncTable.items, 'todo_items', await local.dirtyItems());
    return count;
  }

  Future<int> _pull() async {
    var changed = 0;

    Future<List<Map<String, dynamic>>> fetch(SyncTable table) async {
      final key = 'pull_${table.name}';
      final cursor = await local.getState(key);
      // Etwas Überlappung, damit spät committete Änderungen nicht verloren
      // gehen. Bereits bekannte Zeilen werden beim Anwenden übersprungen.
      final since = cursor == null
          ? null
          : DateTime.parse(cursor)
              .subtract(pullOverlap)
              .toUtc()
              .toIso8601String();
      final rows = await remote.changedSince(table, since);
      if (rows.isNotEmpty) {
        await local.setState(key, rows.last['updated_at'] as String);
      }
      return rows;
    }

    for (final r in await fetch(SyncTable.lists)) {
      if (await local.applyRemoteList(r)) changed++;
    }

    // Unterkategorien: so lange anwenden, bis keine mehr auf Eltern warten
    var pending = await fetch(SyncTable.categories);
    while (pending.isNotEmpty) {
      final waiting = <Map<String, dynamic>>[];
      for (final r in pending) {
        final applied = await local.applyRemoteCategory(r);
        if (applied == null) {
          waiting.add(r);
        } else if (applied) {
          changed++;
        }
      }
      if (waiting.length == pending.length) break; // Eltern fehlen dauerhaft
      pending = waiting;
    }

    for (final r in await fetch(SyncTable.items)) {
      if (await local.applyRemoteItem(r)) changed++;
    }
    return changed;
  }

  Future<DateTime?> lastSync() async {
    final v = await local.getState('last_sync');
    return v == null ? null : DateTime.parse(v).toLocal();
  }

  void dispose() => _changes.close();
}
