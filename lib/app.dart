import 'dart:async';

import 'package:flutter/material.dart';
import 'screens/introduction_screen.dart';
import 'package:provider/provider.dart';

import 'config/premium_checkout.dart';
import 'l10n/locale_controller.dart';
import 'screens/login_screen.dart';
import 'services/album_service.dart';
import 'services/auth_service.dart';
import 'services/backup_ledger.dart';
import 'services/backup_service.dart';
import 'services/gallery_service.dart';
import 'services/google_play_billing.dart';
import 'services/media_access.dart';
import 'services/settings_service.dart';
import 'services/storage.dart';
import 'theme/app_theme.dart';
import 'theme/theme_mode_controller.dart';
import 'widgets/main_shell.dart';
import 'widgets/offline_banner.dart';
import 'widgets/pixelfox_logo.dart';

class PixelfoxApp extends StatelessWidget {
  const PixelfoxApp({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = context.watch<LocaleController>();
    final themeMode = context.watch<ThemeModeController>();
    final auth = context.watch<AuthService>();
    final offline = auth.initialized && auth.isOffline;
    return MaterialApp(
      title: locale.strings.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode.materialThemeMode,
      themeAnimationDuration: Duration.zero,
      locale: Locale(locale.locale.code),
      builder: (context, child) {
        return Column(
          children: [
            if (offline)
              OfflineBanner(
                message: auth.isAuthenticated
                    ? locale.strings.offlineBanner
                    : locale.strings.offlineLoginBanner,
              ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: offline,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
      home: const _RootGate(),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    if (!auth.initialized) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const PixelfoxLogo(size: 72),
              const SizedBox(height: 20),
              CircularProgressIndicator(color: AppTheme.foxOrange),
            ],
          ),
        ),
      );
    }

    final settings = context.watch<SettingsService>();
    if (!settings.introductionCompleted) {
      return IntroductionScreen(onFinish: settings.completeIntroduction);
    }

    if (!auth.isAuthenticated) {
      return const LoginScreen();
    }

    return const _AuthenticatedShell();
  }
}

class _AuthenticatedShell extends StatefulWidget {
  const _AuthenticatedShell();

  @override
  State<_AuthenticatedShell> createState() => _AuthenticatedShellState();
}

class _AuthenticatedShellState extends State<_AuthenticatedShell>
    with WidgetsBindingObserver {
  BackupService? _backup;
  GalleryService? _gallery;
  AlbumService? _albums;
  AuthService? _auth;
  bool _booting = false;
  bool _wasOffline = false;
  bool _listensForPlayUpdates = false;
  bool _playSyncing = false;
  bool _playSyncRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.read<AuthService>();
    if (!identical(_auth, auth)) {
      _auth?.removeListener(_onAuth);
      _auth = auth;
      _wasOffline = auth.isOffline;
      auth.addListener(_onAuth);
    }
    if (_backup != null || _booting) return;
    _booting = true;
    final settings = context.read<SettingsService>();
    final ledger = context.read<BackupLedger>();
    final prefs = context.read<PrefsStore>();
    _backup = BackupService(
      settings: settings,
      ledger: ledger,
      maxUploadBytes: () => auth.profile?.maxUploadBytes,
      planChanges: auth,
      serverReachable: () => !auth.isOffline,
      accountUserId: () => auth.profile?.id,
      clientProvider: () {
        final client = auth.client;
        if (client == null) {
          throw StateError('Not authenticated');
        }
        return client;
      },
    );
    _gallery = GalleryService(
      prefs: prefs,
      userId: () => auth.profile?.id,
      clientProvider: () {
        final client = auth.client;
        if (client == null) throw StateError('Not authenticated');
        return client;
      },
    );
    _albums = AlbumService(
      clientProvider: () {
        final client = auth.client;
        if (client == null) throw StateError('Not authenticated');
        return client;
      },
    );
    _backup!.startAutoScan();
    if (googlePlayCheckoutSupported()) {
      const GooglePlayBilling().listenForPurchaseUpdates(
        () => unawaited(_recoverPlayPurchases()),
      );
      _listensForPlayUpdates = true;
      unawaited(_recoverPlayPurchases());
    }
    // Request runtime photo/storage access before the first scan on mobile.
    // Do not scan when denied — avoids sticky raw exception text on Home.
    unawaited(_bootstrapInventory(auth, settings, ledger));
  }

  Future<void> _bootstrapInventory(
    AuthService auth,
    SettingsService settings,
    BackupLedger ledger,
  ) async {
    await ledger.ensureUser(auth.profile?.id);
    if (settings.hasFolders && MediaAccess.isRuntimePermissionRequired) {
      final result = await MediaAccess().ensureReadAccess();
      if (result == MediaAccessResult.denied ||
          result == MediaAccessResult.permanentlyDenied) {
        // Leave idle without a failed status; Home actions show localized snacks.
        return;
      }
    }
    await _backup?.refreshInventory();
  }

  void _onAuth() {
    final auth = _auth;
    if (auth == null || !mounted) return;
    final offline = auth.isOffline;
    final cameOnline = _wasOffline && !offline;
    _wasOffline = offline;
    if (cameOnline) {
      unawaited(_onAccountOnline(auth));
      unawaited(_recoverPlayPurchases());
    }
  }

  Future<void> _onAccountOnline(AuthService auth) async {
    final ledger = context.read<BackupLedger>();
    await ledger.ensureUser(auth.profile?.id);
    if (!mounted) return;
    await _backup?.refreshInventory();
    if (!mounted) return;
    await _gallery?.refresh();
  }

  Future<void> _recoverPlayPurchases() async {
    if (!googlePlayCheckoutSupported() || !mounted) return;
    _playSyncRequested = true;
    if (_playSyncing) return;
    _playSyncing = true;
    try {
      while (_playSyncRequested && mounted) {
        _playSyncRequested = false;
        final auth = _auth;
        final userId = auth?.profile?.id;
        if (auth == null || userId == null || auth.isOffline) continue;
        final apiKey = auth.apiKey;
        final token = auth.accessToken;
        final client = auth.client;
        if (client == null) continue;
        bool sameAccount() =>
            mounted &&
            identical(_auth, auth) &&
            auth.profile?.id == userId &&
            auth.apiKey == apiKey &&
            auth.accessToken == token;
        try {
          const billing = GooglePlayBilling();
          final purchases = await billing.purchases();
          if (!sameAccount() || purchases.isEmpty) continue;
          final results = await billing.sync(
            client,
            purchases,
            restoring: true,
          );
          if (sameAccount() && results.isNotEmpty) {
            await auth.refreshProfile(silent: true);
          }
        } catch (_) {
          // A foreground event or the manual restore can retry.
        } finally {
          client.close();
        }
      }
    } finally {
      _playSyncing = false;
    }
  }

  Future<void> _refreshOnResume() async {
    final backup = _backup;
    if (backup == null || !mounted) return;

    // Always re-check media access first (even when inventory is fresh) so a
    // grant in system settings is observed; only the scan itself is throttled.
    final settings = context.read<SettingsService>();
    final auth = context.read<AuthService>();
    if (settings.hasFolders && MediaAccess.isRuntimePermissionRequired) {
      final result = await MediaAccess().ensureReadAccess();
      if (result == MediaAccessResult.denied ||
          result == MediaAccessResult.permanentlyDenied) {
        // Skip quiet scan so we do not re-apply a sticky access error.
        // After the user grants access in system settings, ensureReadAccess
        // returns granted and the scan below clears any prior error.
        return;
      }
    }
    // A plan bought in the browser is invisible until the profile is reloaded.
    // The scan below then moves files that fit the new cap back to pending.
    await auth.refreshProfile();
    if (!mounted) return;

    // quiet: never show “Looking for photos…” on resume.
    // throttle: skip if we just scanned successfully (failed scans do not
    // arm the throttle — see BackupService._performInventoryScan).
    await backup.refreshInventory(
      quiet: true,
      throttle: true,
      incremental: true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final backup = _backup;
    if (backup == null) return;
    switch (state) {
      case AppLifecycleState.resumed:
        // No-op if the timer is already running (avoids notify churn).
        backup.startAutoScan();
        unawaited(_refreshOnResume());
        unawaited(_recoverPlayPurchases());
      case AppLifecycleState.inactive:
        // Notification shade / app switcher peek — keep the timer, do not
        // stop/start + rescan (that caused long loading flashes).
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        backup.stopAutoScan();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_listensForPlayUpdates) {
      const GooglePlayBilling().listenForPurchaseUpdates(null);
    }
    _auth?.removeListener(_onAuth);
    _backup?.dispose();
    _gallery?.dispose();
    _albums?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BackupService>.value(value: _backup!),
        ChangeNotifierProvider<GalleryService>.value(value: _gallery!),
        ChangeNotifierProvider<AlbumService>.value(value: _albums!),
      ],
      child: const MainShell(),
    );
  }
}
