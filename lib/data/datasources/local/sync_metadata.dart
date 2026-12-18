// Data Layer - Metadaten für späteren Cloud-Sync (uuid, updated_at)

import 'package:uuid/uuid.dart';

/// Ergänzt Datenbank-Maps um Sync-Metadaten.
///
/// - `uuid`: global eindeutige ID, wird nur beim Einfügen vergeben und danach
///   nie überschrieben (Update-Maps enthalten kein `uuid`).
/// - `updated_at`: Zeitpunkt der letzten lokalen Änderung (ms seit Epoch).
/// - `sync_dirty`: 1 = lokale Änderung, die noch nicht hochgeladen wurde.
class SyncMetadata {
  static const Uuid _uuid = Uuid();

  /// Überschreibbar in Tests für feste Zeitstempel.
  static DateTime Function() clock = DateTime.now;

  static Map<String, dynamic> forInsert(Map<String, dynamic> values) {
    return {
      ...values,
      'uuid': _uuid.v4(),
      'updated_at': clock().millisecondsSinceEpoch,
      'sync_dirty': 1,
    };
  }

  static Map<String, dynamic> forUpdate(Map<String, dynamic> values) {
    final map = Map<String, dynamic>.from(values)..remove('uuid');
    map['updated_at'] = clock().millisecondsSinceEpoch;
    map['sync_dirty'] = 1;
    return map;
  }
}
