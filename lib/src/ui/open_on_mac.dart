import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../api/mac_opener.dart';
import '../state/app_controller.dart';
import '../sync/sync_engine.dart';

/// Opens Fire Tools on the Mac that does not answer. Shows nothing when that computer has no helper.
class OpenOnMacBar extends ConsumerStatefulWidget {
  const OpenOnMacBar({super.key, required this.helper});

  final Uri helper;

  @override
  ConsumerState<OpenOnMacBar> createState() => _OpenOnMacBarState();
}

class _OpenOnMacBarState extends ConsumerState<OpenOnMacBar> {
  static const _reconnects = 10;

  late final MacOpener _opener = ref.read(dependenciesProvider).macOpener(widget.helper);
  bool _available = false;
  bool _opening = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _opener.close();
    super.dispose();
  }

  Future<void> _look() async {
    final available = await _opener.available();
    if (mounted) setState(() => _available = available);
  }

  Future<void> _open() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _opening = true;
      _problem = null;
    });
    String? problem;
    try {
      await _opener.open();
      problem = l10n.openOnMacNoAnswer;
      for (var attempt = 0; attempt < _reconnects && mounted; attempt++) {
        await ref.read(appControllerProvider.notifier).syncNow();
        if (!mounted || ref.read(appControllerProvider).sync.phase != SyncPhase.offline) return;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    } on MacOpenException catch (error) {
      problem = error.reason ?? l10n.openOnMacFailed;
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final problem = _problem;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              key: const Key('open-on-mac'),
              onPressed: _opening ? null : _open,
              child: Text(_opening ? l10n.openOnMacOpening : l10n.openOnMac),
            ),
            if (problem != null)
              Semantics(
                liveRegion: true,
                child: Text(problem, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
      ),
    );
  }
}
