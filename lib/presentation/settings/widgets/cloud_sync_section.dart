// Presentation - Einstellungen: Cloud-Sync (Anmelden per E-Mail-Code)

import 'package:flutter/material.dart';

import '../../../core/di/injection.dart';
import '../../../core/services/cloud_auth_service.dart';
import '../../../data/sync/cloud_sync_controller.dart';

class CloudSyncSection extends StatefulWidget {
  const CloudSyncSection({super.key});

  @override
  State<CloudSyncSection> createState() => _CloudSyncSectionState();
}

class _CloudSyncSectionState extends State<CloudSyncSection> {
  CloudSyncController get _ctrl => cloudSync!;
  ICloudAuthService get _auth => _ctrl.auth;
  DateTime? _lastSync;

  @override
  void initState() {
    super.initState();
    _loadLastSync();
  }

  Future<void> _loadLastSync() async {
    final t = await _ctrl.sync.lastSync();
    if (mounted) setState(() => _lastSync = t);
  }

  @override
  Widget build(BuildContext context) {
    if (!_auth.isSignedIn) {
      return ListTile(
        leading: const Icon(Icons.cloud_outlined),
        title: const Text('Anmelden für Cloud-Sync'),
        subtitle: const Text(
            'Ausgewählte Listen auf mehreren Geräten nutzen. Anmeldung per E-Mail-Code.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _signIn,
      );
    }

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.cloud_done_outlined),
          title: Text('Angemeldet als ${_auth.email ?? ''}'),
          subtitle: const Text(
              'Listen über Gedrückthalten → „In Cloud speichern“ hinzufügen.'),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _ctrl.isSyncing,
          builder: (context, syncing, _) => ValueListenableBuilder<String?>(
            valueListenable: _ctrl.lastError,
            builder: (context, error, _) => ListTile(
              leading: syncing
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(error == null ? Icons.sync : Icons.sync_problem),
              title: const Text('Jetzt synchronisieren'),
              subtitle: Text(error != null
                  ? 'Letzter Versuch fehlgeschlagen (offline?)'
                  : _lastSync == null
                      ? 'Noch nicht synchronisiert'
                      : 'Zuletzt: ${_format(_lastSync!)}'),
              enabled: !syncing,
              onTap: () async {
                await _ctrl.syncNow();
                await _loadLastSync();
              },
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Abmelden'),
          subtitle: const Text('Daten bleiben auf diesem Gerät erhalten'),
          onTap: _signOut,
        ),
      ],
    );
  }

  String _format(DateTime t) =>
      '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}. '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abmelden?'),
        content: const Text(
            'Deine Listen bleiben auf diesem Gerät. Sie werden nicht mehr mit der Cloud abgeglichen.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Abmelden')),
        ],
      ),
    );
    if (ok != true) return;
    await _ctrl.signOut();
    if (mounted) setState(() {});
  }

  Future<void> _signIn() async {
    final signedIn = await showDialog<bool>(
      context: context,
      builder: (_) => _SignInDialog(auth: _auth),
    );
    if (signedIn == true) {
      await _ctrl.syncNow();
      await _loadLastSync();
      if (mounted) setState(() {});
    }
  }
}

class _SignInDialog extends StatefulWidget {
  final ICloudAuthService auth;
  const _SignInDialog({required this.auth});

  @override
  State<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends State<_SignInDialog> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _consent = false;
  bool _codeSent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      setState(() => _error = _codeSent
          ? 'Code ungültig oder abgelaufen.'
          : 'Code konnte nicht gesendet werden. Bitte E-Mail und Verbindung prüfen.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final emailValid = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());
    return AlertDialog(
      title: const Text('Cloud-Sync'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_codeSent) ...[
              const Text(
                'Gespeichert werden nur deine E-Mail-Adresse und die Listen, die du '
                'ausdrücklich in die Cloud legst. Server-Standort: Frankfurt (EU). '
                'Kein Tracking. Du kannst dich jederzeit abmelden.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'E-Mail'),
                onChanged: (_) => setState(() {}),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _consent,
                onChanged: (v) => setState(() => _consent = v ?? false),
                title: const Text('Ich bin mit der Speicherung einverstanden.'),
              ),
            ] else ...[
              Text('Wir haben einen Code an ${_email.text.trim()} geschickt.'),
              const SizedBox(height: 12),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                decoration: const InputDecoration(labelText: 'Code aus der E-Mail'),
                onChanged: (_) => setState(() {}),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Abbrechen'),
        ),
        if (!_codeSent)
          FilledButton(
            onPressed: _busy || !_consent || !emailValid
                ? null
                : () => _run(() async {
                      await widget.auth.sendCode(_email.text);
                      setState(() => _codeSent = true);
                    }),
            child: const Text('Code senden'),
          )
        else
          FilledButton(
            onPressed: _busy || _code.text.trim().length < 6
                ? null
                : () => _run(() async {
                      await widget.auth.verifyCode(_email.text, _code.text);
                      if (mounted) Navigator.pop(this.context, true);
                    }),
            child: const Text('Anmelden'),
          ),
      ],
    );
  }
}
