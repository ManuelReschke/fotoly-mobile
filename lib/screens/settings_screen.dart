import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/api_config.dart';
import '../config/app_info.dart';
import '../config/premium_checkout.dart';
import '../l10n/l10n_scope.dart';
import '../l10n/user_error_l10n.dart';
import '../models/backup_folder.dart';
import '../models/pixelfox_album.dart';
import '../services/auth_service.dart';
import '../services/media_access_ui.dart';
import '../services/settings_service.dart';
import '../theme/app_theme.dart';
import '../widgets/album_picker_sheet.dart';
import '../widgets/appearance_card.dart';
import '../widgets/branded_app_bar.dart';
import '../widgets/folders_backup_card.dart';
import '../widgets/full_sync_card.dart';
import '../widgets/gravatar_avatar.dart';
import '../widgets/language_card.dart';
import '../widgets/premium_upsell_card.dart';
import '../widgets/storage_usage_card.dart';
import 'introduction_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _manualController = TextEditingController();
  bool _picking = false;
  bool _refreshingProfile = false;

  bool get _folderPickerSupported => !kIsWeb;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshProfile(silent: true);
    });
  }

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _refreshProfile({bool silent = false}) async {
    if (_refreshingProfile) return;
    setState(() => _refreshingProfile = true);
    final ok = await context.read<AuthService>().refreshProfile();
    if (!mounted) return;
    setState(() => _refreshingProfile = false);
    if (!silent && !ok) {
      _snack(context.l10nRead.couldNotRefreshStorage);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openWebsite() async {
    final s = context.l10nRead;
    try {
      final opened = await launchUrl(
        ApiConfig.websiteHomeUrl,
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {
      // The launcher can fail by throwing or by returning false.
    }
    _snack(s.openWebsiteFailed);
  }

  Future<void> _openAccountDeletionPage() async {
    final s = context.l10nRead;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.deleteAccountConfirmTitle),
        content: Text(s.deleteAccountConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancelAction),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(s.deleteAccountConfirmAction),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    try {
      final opened = await launchUrl(
        ApiConfig.accountDeletionUrl,
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {
      // The launcher can fail by throwing or by returning false.
    }
    _snack(s.accountDeletionOpenFailed);
  }

  Future<void> _confirmLogout() async {
    final s = context.l10nRead;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.logoutConfirmTitle),
        content: Text(s.logoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancelAction),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(s.logoutConfirmAction),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await context.read<AuthService>().logout();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<List<PixelfoxAlbum>> _loadAlbums() async {
    final client = context.read<AuthService>().client;
    if (client == null) return [];
    return client.listAlbums();
  }

  /// Pick album mapping after a path is known, then persist the folder.
  Future<void> _finishAddFolder(String path) async {
    final s = context.l10nRead;
    final pick = await showAlbumPickerSheet(
      context: context,
      loadAlbums: _loadAlbums,
      folderPath: path,
    );
    if (!mounted || pick == null) return;

    await context.read<SettingsService>().addFolder(
      path,
      albumId: pick.albumId,
      albumTitle: pick.albumTitle,
    );
    if (!mounted) return;
    final albumPart = pick.albumTitle != null ? ' → ${pick.albumTitle}' : '';
    _snack('${s.addedFolder(path)}$albumPart');
  }

  Future<void> _changeAlbum(BackupFolder folder) async {
    final pick = await showAlbumPickerSheet(
      context: context,
      loadAlbums: _loadAlbums,
      folderPath: folder.path,
      selectedAlbumId: folder.albumId,
    );
    if (!mounted || pick == null) return;
    await context.read<SettingsService>().updateFolderAlbum(
      folder.path,
      albumId: pick.albumId,
      albumTitle: pick.albumTitle,
    );
  }

  Future<void> _confirmRemoveFolder(String path) async {
    final s = context.l10nRead;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.removeFolderConfirmTitle),
        content: Text(s.removeFolderConfirmBody(path)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancelAction),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(s.removeFolderConfirmAction),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await context.read<SettingsService>().removeFolder(path);
  }

  Future<void> _pickFolder() async {
    final s = context.l10nRead;
    if (!_folderPickerSupported) {
      _snack(s.folderPickerUnavailable);
      return;
    }

    final ok = await ensureMediaAccessOrSnack(context, strings: s);
    if (!mounted || !ok) return;

    setState(() => _picking = true);
    try {
      // file_picker ≥11: static API (platform instance API removed).
      final path = await FilePicker.getDirectoryPath(dialogTitle: s.pickFolder);
      if (!mounted) return;
      if (path == null) {
        _snack(s.noFolderSelected);
        return;
      }
      await _finishAddFolder(path);
    } catch (e) {
      _snack(localizeUserError(s, '$e', fallback: s.folderPickFailed));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _addManual() async {
    final s = context.l10nRead;
    final path = _manualController.text.trim();
    if (path.isEmpty) return;

    if (!kIsWeb) {
      final ok = await ensureMediaAccessOrSnack(context, strings: s);
      if (!mounted || !ok) return;
    }

    _manualController.clear();
    if (kIsWeb) {
      // Still allow mapping on web for UI testing.
      await _finishAddFolder(path);
      if (mounted) _snack(s.pathSavedUiOnly);
      return;
    }
    await _finishAddFolder(path);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final settings = context.watch<SettingsService>();
    final auth = context.watch<AuthService>();
    final profile = auth.profile;
    // System nav / gesture bar — keep logout + footer above it.
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurface.withValues(alpha: 0.45);

    return Scaffold(
      appBar: BrandedAppBar(title: s.settingsTitle, showLogo: false),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + bottomInset),
        children: [
          if (profile != null) ...[
            Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: GravatarAvatar(
                  email: profile.email,
                  size: 48,
                  borderColor: AppTheme.foxOrange.withValues(alpha: 0.2),
                  backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                ),
                title: Text(
                  profile.username,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                isThreeLine: profile.createdAt != null,
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.plan.trim().isEmpty
                          ? profile.email
                          : '${s.planLabel(profile.plan)} · ${profile.email}',
                    ),
                    if (profile.createdAt != null)
                      Text(s.registeredSince(profile.createdAt!)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            StorageUsageCard(
              profile: profile,
              refreshing: _refreshingProfile || auth.loading,
              onRefresh: () => _refreshProfile(),
            ),
            if (premiumUpsellEnabled() && profile.isFreePlan) ...[
              const SizedBox(height: 12),
              const PremiumUpsellCard(),
            ],
            const SizedBox(height: 12),
          ],
          FoldersBackupCard(
            folders: settings.backupFolders,
            manualController: _manualController,
            picking: _picking,
            onPickFolder: _pickFolder,
            onAddPath: _addManual,
            onRemoveFolder: _confirmRemoveFolder,
            onChangeAlbum: _changeAlbum,
          ),
          const SizedBox(height: 12),
          const AppearanceCard(),
          const SizedBox(height: 12),
          const LanguageCard(),
          const SizedBox(height: 12),
          const FullSyncCard(),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              horizontalTitleGap: 12,
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.foxOrange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.menu_book_outlined,
                  color: AppTheme.foxOrange,
                ),
              ),
              title: Text(
                s.introTitle,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                s.introReplaySubtitle,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (routeContext) => IntroductionScreen(
                    onFinish: () => Navigator.pop(routeContext),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.public_outlined, color: scheme.primary),
              title: Text(s.openWebsite),
              subtitle: Text(s.openWebsiteSubtitle),
              trailing: const Icon(Icons.open_in_new),
              onTap: _openWebsite,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.person_remove_outlined, color: scheme.error),
              title: Text(s.deleteAccount),
              subtitle: Text(s.deleteAccountSubtitle),
              trailing: const Icon(Icons.open_in_new),
              onTap: _openAccountDeletionPage,
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: _confirmLogout,
            icon: const Icon(Icons.logout),
            label: Text(s.logOut),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.onSurface.withValues(alpha: 0.75),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 28),
          Text(
            s.appVersionLabel(AppInfo.displayVersion),
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 4),
          Text(
            AppInfo.websiteHost,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: muted),
          ),
        ],
      ),
    );
  }
}
