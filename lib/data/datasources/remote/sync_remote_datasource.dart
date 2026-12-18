// Data Layer - Remote-Datenquelle (Supabase) für den Cloud-Sync

import 'package:supabase_flutter/supabase_flutter.dart';

/// Tabellen in Supabase, siehe supabase/migrations.
enum SyncTable {
  lists('lists'),
  categories('categories'),
  items('todo_items');

  final String name;
  const SyncTable(this.name);
}

abstract class ISyncRemoteDataSource {
  Future<void> upsert(SyncTable table, List<Map<String, dynamic>> rows);

  /// Markiert eine Zeile in der Cloud als gelöscht (Soft-Delete).
  Future<void> markDeleted(SyncTable table, String id, DateTime deletedAt);

  /// Alle Zeilen (inkl. gelöschter), die nach [since] geändert wurden.
  /// RLS liefert nur Listen, in denen der Nutzer Mitglied ist.
  Future<List<Map<String, dynamic>>> changedSince(SyncTable table, String? since);
}

class SupabaseSyncRemoteDataSource implements ISyncRemoteDataSource {
  final SupabaseClient client;

  SupabaseSyncRemoteDataSource(this.client);

  @override
  Future<void> upsert(SyncTable table, List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    await client.from(table.name).upsert(rows, onConflict: 'id');
  }

  @override
  Future<void> markDeleted(SyncTable table, String id, DateTime deletedAt) async {
    await client
        .from(table.name)
        .update({'deleted_at': deletedAt.toUtc().toIso8601String()})
        .eq('id', id);
  }

  @override
  Future<List<Map<String, dynamic>>> changedSince(
      SyncTable table, String? since) async {
    const pageSize = 1000;
    final result = <Map<String, dynamic>>[];
    var from = 0;
    while (true) {
      var query = client.from(table.name).select();
      if (since != null) query = query.gt('updated_at', since);
      final page = await query
          .order('updated_at', ascending: true)
          .order('id', ascending: true)
          .range(from, from + pageSize - 1);
      result.addAll(page);
      if (page.length < pageSize) break;
      from += pageSize;
    }
    return result;
  }
}
