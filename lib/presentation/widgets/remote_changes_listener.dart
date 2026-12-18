// Presentation - Lädt Daten neu, wenn der Cloud-Sync Änderungen geholt hat.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/di/injection.dart';

class RemoteChangesListener extends StatefulWidget {
  final void Function(BuildContext context) onChange;
  final Widget child;

  const RemoteChangesListener({
    super.key,
    required this.onChange,
    required this.child,
  });

  @override
  State<RemoteChangesListener> createState() => _RemoteChangesListenerState();
}

class _RemoteChangesListenerState extends State<RemoteChangesListener> {
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = cloudSync?.remoteChanges.listen((_) {
      if (mounted) widget.onChange(context);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
