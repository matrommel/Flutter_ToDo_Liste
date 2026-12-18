// Presentation - Button im Optionen-Dialog: Liste in die Cloud legen / entfernen

import 'package:flutter/material.dart';

import '../../core/di/injection.dart';
import '../../data/sync/cloud_sync_controller.dart';
import '../../domain/entities/category.dart';

class CloudListButton extends StatelessWidget {
  final Category category;
  final BuildContext dialogContext;
  final BuildContext parentContext;
  final VoidCallback onUpdate;

  const CloudListButton({
    super.key,
    required this.category,
    required this.dialogContext,
    required this.parentContext,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = cloudSync!;
    return FutureBuilder<bool>(
      future: ctrl.local.isCloudList(category.id!),
      builder: (context, snap) {
        final isCloud = snap.data ?? false;
        return FilledButton.tonalIcon(
          onPressed: !snap.hasData
              ? null
              : () async {
                  Navigator.of(dialogContext).pop();
                  if (isCloud) {
                    await _disable(ctrl);
                  } else {
                    await _enable(ctrl);
                  }
                },
          icon: Icon(isCloud ? Icons.cloud_off_outlined : Icons.cloud_upload_outlined),
          label: Text(isCloud ? 'Aus der Cloud entfernen' : 'In Cloud speichern'),
        );
      },
    );
  }

  void _snack(String text) {
    if (!parentContext.mounted) return;
    ScaffoldMessenger.of(parentContext).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _enable(CloudSyncController ctrl) async {
    if (!ctrl.auth.isSignedIn) {
      _snack('Bitte zuerst in den Einstellungen für den Cloud-Sync anmelden.');
      return;
    }
    if (category.isProtected) {
      final ok = await showDialog<bool>(
        context: parentContext,
        builder: (c) => AlertDialog(
          title: const Text('Geschützte Liste'),
          content: const Text(
              'Diese Liste ist per Fingerabdruck/Face ID geschützt. In der Cloud '
              'gilt dieser Schutz nicht. Trotzdem hochladen?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Abbrechen')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Hochladen')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await ctrl.enableList(category.id!);
    onUpdate();
    _snack(ctrl.lastError.value == null
        ? '☁️ "${category.name}" wird mit der Cloud synchronisiert'
        : '"${category.name}" wird hochgeladen, sobald eine Verbindung besteht');
  }

  Future<void> _disable(CloudSyncController ctrl) async {
    final ok = await showDialog<bool>(
      context: parentContext,
      builder: (c) => AlertDialog(
        title: const Text('Aus der Cloud entfernen?'),
        content: const Text(
            'Auf diesem Gerät bleibt die Liste erhalten. In der Cloud und auf '
            'deinen anderen Geräten wird sie gelöscht.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Entfernen')),
        ],
      ),
    );
    if (ok != true) return;
    await ctrl.disableList(category.id!);
    onUpdate();
    _snack('"${category.name}" ist nur noch lokal gespeichert');
  }
}
