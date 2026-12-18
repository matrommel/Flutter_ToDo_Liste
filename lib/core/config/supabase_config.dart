// Core - Supabase-Konfiguration
//
// Werte werden beim Bauen übergeben, nicht im Code gespeichert:
//   flutter run --dart-define=SUPABASE_URL=https://xyz.supabase.co \
//               --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
// Ohne diese Werte ist der Cloud-Sync ausgeblendet und die App rein lokal.

import 'package:flutter/foundation.dart' show kIsWeb;

class SupabaseConfig {
  static const url = String.fromEnvironment('SUPABASE_URL');
  static const publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  /// Cloud-Sync gibt es vorerst nur mobil (sqflite), nicht im Web.
  static bool get isEnabled => !kIsWeb && url != '' && publishableKey != '';
}
