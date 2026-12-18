// Data Layer - Steuert, wann synchronisiert wird:
// beim Start, nach dem Anmelden, wenn die App in den Vordergrund kommt
// und regelmäßig, solange sie offen ist.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:matzo/core/services/cloud_auth_service.dart';
import 'package:matzo/data/sync/sync_local_store.dart';
import 'package:matzo/data/sync/sync_service.dart';

class CloudSyncController with WidgetsBindingObserver {
  static const interval = Duration(seconds: 60);

  final ICloudAuthService auth;
  final SyncService sync;
  final SyncLocalStore local;

  /// Letzter Fehler (null = alles gut). Für die Anzeige in den Einstellungen.
  final ValueNotifier<String?> lastError = ValueNotifier(null);
  final ValueNotifier<bool> isSyncing = ValueNotifier(false);

  Timer? _timer;
  StreamSubscription<bool>? _authSub;

  CloudSyncController({
    required this.auth,
    required this.sync,
    required this.local,
  });

  Stream<void> get remoteChanges => sync.remoteChanges;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _authSub = auth.signedInChanges.listen((signedIn) {
      if (signedIn) syncNow();
    });
    _timer = Timer.periodic(interval, (_) => syncNow());
    syncNow();
  }

  Future<void> syncNow() async {
    if (!auth.isSignedIn) return;
    isSyncing.value = true;
    try {
      await sync.syncNow();
      lastError.value = null;
    } catch (e) {
      // Offline oder Serverfehler: beim nächsten Durchlauf erneut versuchen
      lastError.value = e.toString();
    } finally {
      isSyncing.value = false;
    }
  }

  Future<void> enableList(int categoryId) async {
    await local.enableCloudList(categoryId);
    await syncNow();
  }

  Future<void> disableList(int categoryId) async {
    await local.disableCloudList(
        categoryId, DateTime.now().millisecondsSinceEpoch);
    await syncNow();
  }

  /// Abmelden: lokale Daten bleiben, Sync-Zustand wird zurückgesetzt.
  Future<void> signOut() async {
    await syncNow(); // offene Änderungen noch hochladen
    await auth.signOut();
    await local.resetAll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) syncNow();
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _authSub?.cancel();
  }
}
