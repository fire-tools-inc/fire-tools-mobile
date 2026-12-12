import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'state/app_controller.dart';
import 'sync/sync_engine.dart';
import 'ui/blocking_screens.dart';
import 'ui/home_screen.dart';
import 'ui/pair_screen.dart';

/// Teal of the Fire Tools desktop theme.
const _brand = Color(0xFF14B8A6);

class FireToolsApp extends ConsumerStatefulWidget {
  const FireToolsApp({super.key, this.scanner});

  /// QR scanner override for tests.
  final QrScanner? scanner;

  @override
  ConsumerState<FireToolsApp> createState() => _FireToolsAppState();
}

class _FireToolsAppState extends ConsumerState<FireToolsApp> {
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onStateChange: (state) =>
        ref.read(appControllerProvider.notifier).setForeground(state == AppLifecycleState.resumed),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final Widget home = switch (app.stage) {
      AppStage.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
      AppStage.unpaired => widget.scanner == null ? const PairScreen() : PairScreen(scanner: widget.scanner!),
      AppStage.paired => switch (app.sync.phase) {
        SyncPhase.revoked => const RevokedScreen(),
        SyncPhase.conflict => const ConflictScreen(),
        _ => const HomeScreen(),
      },
    };
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      // Dark is the Fire Tools default, also on a device set to light.
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _brand, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );
  }
}
