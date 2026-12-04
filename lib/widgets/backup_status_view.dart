import 'package:flutter/material.dart';

import '../config/app_brand.dart';
import '../config/premium_checkout.dart';
import '../l10n/backup_error_l10n.dart';
import '../l10n/l10n_scope.dart';
import '../models/backup_status.dart';
import '../models/upload_size_policy.dart';
import '../services/file_scanner.dart';
import '../screens/local_file_viewer.dart';
import '../theme/app_theme.dart';
import 'local_file_thumbnail.dart';

List<Color> _heroColors(
  BuildContext context,
  List<Color> light,
  List<Color> dark,
) {
  return Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// Creative home visual bound to [BackupStatus] phases + pending inventory.
class BackupStatusView extends StatelessWidget {
  const BackupStatusView({
    super.key,
    required this.status,
    this.pending = const [],
    this.tooLarge = const [],
    this.maxUploadBytes,
    this.onUnlockPlan,
    this.securedCount = 0,
    this.scanning = false,
    this.onSecureCamera,
    this.securingCamera = false,
    this.onChooseFolders,
  });

  final BackupStatus status;
  final List<LocalImageFile> pending;

  /// Files the current plan will not accept. Kept out of [pending].
  final List<LocalImageFile> tooLarge;

  /// Profile cap used in the oversized copy. Null hides the number.
  final int? maxUploadBytes;

  /// Opens the pricing page for Premium or Premium Max.
  final VoidCallback? onUnlockPlan;

  final int securedCount;
  final bool scanning;

  /// When set, the empty state offers the standard camera folder.
  final VoidCallback? onSecureCamera;

  /// True while the camera folder is being added.
  final bool securingCamera;

  /// When set, the empty state can open folder settings for another path.
  final VoidCallback? onChooseFolders;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      switchInCurve: Curves.easeOutBack,
      child: KeyedSubtree(
        key: ValueKey(
          '${status.phase}-${pending.length}-${tooLarge.length}-$securedCount-$scanning',
        ),
        child: _buildForPhase(context),
      ),
    );
  }

  Widget _buildForPhase(BuildContext context) {
    final unlock = externalPremiumCheckoutEnabled() ? onUnlockPlan : null;
    final hero = switch (status.phase) {
      BackupPhase.working => _WorkingHero(status: status),
      BackupPhase.success => _SuccessHero(status: status),
      BackupPhase.failed => _FailedHero(status: status),
      BackupPhase.idle => _IdleHero(
        pending: pending,
        tooLarge: tooLarge,
        maxUploadBytes: maxUploadBytes,
        onUnlockPlan: unlock,
        securedCount: securedCount,
        scanning: scanning,
        onSecureCamera: onSecureCamera,
        securingCamera: securingCamera,
        onChooseFolders: onChooseFolders,
      ),
    };
    if (tooLarge.isEmpty ||
        status.phase == BackupPhase.working ||
        status.phase == BackupPhase.idle) {
      return hero;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        hero,
        const SizedBox(height: 12),
        _OversizedBackupCard(
          files: tooLarge,
          maxUploadBytes: maxUploadBytes,
          onUnlockPlan: unlock,
          showGrid: false,
        ),
      ],
    );
  }
}

class _IdleHero extends StatelessWidget {
  const _IdleHero({
    required this.pending,
    required this.tooLarge,
    required this.maxUploadBytes,
    required this.onUnlockPlan,
    required this.securedCount,
    required this.scanning,
    this.onSecureCamera,
    this.securingCamera = false,
    this.onChooseFolders,
  });

  final List<LocalImageFile> pending;
  final List<LocalImageFile> tooLarge;
  final int? maxUploadBytes;
  final VoidCallback? onUnlockPlan;
  final int securedCount;
  final bool scanning;
  final VoidCallback? onSecureCamera;
  final bool securingCamera;
  final VoidCallback? onChooseFolders;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    if (scanning) {
      return _HeroCard(
        gradient: AppTheme.heroIdle(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppTheme.foxOrange),
            const SizedBox(height: 16),
            Text(
              s.lookingForPhotos,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      );
    }

    if (pending.isNotEmpty && tooLarge.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final pendingHero = _PendingHero(
            pending: pending,
            securedCount: securedCount,
          );
          final oversized = _OversizedBackupCard(
            files: tooLarge,
            maxUploadBytes: maxUploadBytes,
            onUnlockPlan: onUnlockPlan,
            showGrid: false,
          );
          // A scroll view above us already gives infinite height. A fixed
          // home slot does not, and the card used to overflow that slot.
          if (!constraints.maxHeight.isFinite) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [pendingHero, const SizedBox(height: 12), oversized],
            );
          }
          return ListView(
            primary: false,
            padding: EdgeInsets.zero,
            children: [pendingHero, const SizedBox(height: 12), oversized],
          );
        },
      );
    }

    if (pending.isNotEmpty) {
      return _PendingHero(pending: pending, securedCount: securedCount);
    }

    if (tooLarge.isNotEmpty) {
      return _OversizedBackupCard(
        files: tooLarge,
        maxUploadBytes: maxUploadBytes,
        onUnlockPlan: onUnlockPlan,
        showGrid: true,
      );
    }

    if (securedCount > 0) {
      return _AllSecuredHero(securedCount: securedCount);
    }

    return _EmptyReadyHero(
      onSecureCamera: onSecureCamera,
      securingCamera: securingCamera,
      onChooseFolders: onChooseFolders,
    );
  }
}

class _EmptyReadyHero extends StatelessWidget {
  const _EmptyReadyHero({
    this.onSecureCamera,
    this.securingCamera = false,
    this.onChooseFolders,
  });

  final VoidCallback? onSecureCamera;
  final bool securingCamera;
  final VoidCallback? onChooseFolders;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final onSecureCamera = this.onSecureCamera;
    final onChooseFolders = this.onChooseFolders;
    return _HeroCard(
      gradient: AppTheme.heroIdle(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTheme.foxOrange.withValues(alpha: 0.12),
              border: Border.all(
                color: AppTheme.foxOrange.withValues(alpha: 0.35),
                width: 3,
              ),
            ),
            child: Icon(
              Icons.photo_library_outlined,
              size: 56,
              color: AppTheme.foxOrange,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            s.readyWhenYouAre,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            s.readyBody,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.7),
            ),
            textAlign: TextAlign.center,
          ),
          if (onSecureCamera != null) ...[
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.foxOrange,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTheme.foxOrange.withValues(
                    alpha: 0.7,
                  ),
                  disabledForegroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(56),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: securingCamera ? null : onSecureCamera,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (securingCamera)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    else
                      const Icon(Icons.photo_camera_outlined, size: 24),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        s.secureOwnMedia,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (onChooseFolders != null) ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: securingCamera ? null : onChooseFolders,
              child: Text(s.chooseAnotherFolder),
            ),
          ],
        ],
      ),
    );
  }
}

class _PendingHero extends StatelessWidget {
  const _PendingHero({required this.pending, required this.securedCount});

  final List<LocalImageFile> pending;
  final int securedCount;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Fill the middle slot when the page gives a height. The photo grid
        // scrolls inside that slot, so the start page itself does not grow.
        final expand = constraints.maxHeight.isFinite;
        return _HeroCard(
          expand: expand,
          gradient: AppTheme.heroPending(context),
          child: Column(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.foxOrange.withValues(alpha: 0.15),
                    ),
                    child: Icon(
                      Icons.cloud_off_outlined,
                      size: 32,
                      color: AppTheme.foxOrange,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pending.length == 1
                              ? s.onePhotoNotYetSecured()
                              : s.photosNotYetSecured(pending.length),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: scheme.onSurface,
                              ),
                        ),
                        if (securedCount > 0)
                          Text(
                            s.alreadySafeOnPixelfox(securedCount),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: AppTheme.successGreen),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (expand)
                Expanded(child: _PendingThumbGrid(files: pending))
              else
                SizedBox(
                  height: _unboundedPreviewHeight(context),
                  child: _PendingThumbGrid(files: pending),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Cap used only when a parent scroll view gives this card infinite height.
double _unboundedPreviewHeight(BuildContext context) {
  final slot = MediaQuery.sizeOf(context).height * 0.42;
  if (slot < 180) return 180;
  if (slot > 420) return 420;
  return slot;
}

class _OversizedBackupCard extends StatelessWidget {
  const _OversizedBackupCard({
    required this.files,
    required this.maxUploadBytes,
    required this.onUnlockPlan,
    required this.showGrid,
  });

  final List<LocalImageFile> files;
  final int? maxUploadBytes;
  final VoidCallback? onUnlockPlan;
  final bool showGrid;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final offer = offerForOversizedFiles(files);
    final limit = maxUploadBytes;
    final limitLabel = limit == null || limit <= 0
        ? null
        : formatUploadLimit(limit);
    final title = limitLabel == null
        ? s.photosTooLargeForPlan(files.length)
        : s.photosLargerThanPlan(files.length, limitLabel);
    final lines = <String>[
      if (limitLabel != null) s.planUploadLimit(limitLabel),
      if (offer.plan == HigherUploadPlan.premium)
        s.premiumUploadOffer(formatUploadLimit(kPremiumUploadBytes)),
      if (offer.plan == HigherUploadPlan.premiumMax)
        s.premiumMaxUploadOffer(formatUploadLimit(kPremiumMaxUploadBytes)),
      if (offer.beyondEveryPlan > 0)
        s.photosBeyondEveryPlan(offer.beyondEveryPlan),
    ];
    final scheme = Theme.of(context).colorScheme;
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
          ),
        ),
        for (final line in lines) ...[
          const SizedBox(height: 6),
          Text(
            line,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.8),
            ),
          ),
        ],
        if (offer.hasUpsell && onUnlockPlan != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onUnlockPlan,
              child: Text(
                offer.plan == HigherUploadPlan.premiumMax
                    ? s.premiumMaxUpsellCta
                    : s.premiumUpsellCta,
              ),
            ),
          ),
      ],
    );
    final gradient = _heroColors(
      context,
      const [Color(0xFFFFF3D6), Color(0xFFFFE0B2)],
      const [Color(0xFF3A2E1B), Color(0xFF2C2418)],
    );
    if (!showGrid) {
      return _HeroCard(gradient: gradient, child: copy);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final expand = constraints.maxHeight.isFinite;
        return _HeroCard(
          expand: expand,
          gradient: gradient,
          child: Column(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              copy,
              const SizedBox(height: 12),
              if (expand)
                Expanded(
                  child: _PendingThumbGrid(files: files, showSizes: true),
                )
              else
                SizedBox(
                  height: _unboundedPreviewHeight(context),
                  child: _PendingThumbGrid(files: files, showSizes: true),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PendingThumbGrid extends StatefulWidget {
  const _PendingThumbGrid({required this.files, this.showSizes = false});

  final List<LocalImageFile> files;
  final bool showSizes;

  @override
  State<_PendingThumbGrid> createState() => _PendingThumbGridState();
}

class _PendingThumbGridState extends State<_PendingThumbGrid> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const crossAxisCount = 3;
        const spacing = 4.0;
        final tile = constraints.maxWidth.isFinite
            ? (constraints.maxWidth - spacing * (crossAxisCount - 1)) /
                  crossAxisCount
            : 96.0;
        final cacheWidth = (tile * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 512);
        return Scrollbar(
          controller: _controller,
          thumbVisibility: true,
          child: GridView.builder(
            controller: _controller,
            primary: false,
            padding: EdgeInsets.zero,
            physics: const ClampingScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              childAspectRatio: 1,
            ),
            itemCount: widget.files.length,
            itemBuilder: (context, index) {
              final file = widget.files[index];
              return _PendingThumb(
                key: ValueKey(file.path),
                file: file,
                cacheWidth: cacheWidth,
                showSize: widget.showSizes,
                onTap: () => LocalFileViewer.open(
                  context,
                  files: widget.files,
                  initialIndex: index,
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _PendingThumb extends StatelessWidget {
  const _PendingThumb({
    super.key,
    required this.file,
    required this.cacheWidth,
    this.showSize = false,
    this.onTap,
  });

  final LocalImageFile file;
  final int cacheWidth;
  final bool showSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final sizeLabel = formatUploadLimit(file.sizeBytes);
    final label = showSize ? '${file.name}, $sizeLabel' : file.name;
    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: LocalFileThumbnail(path: file.path, cacheWidth: cacheWidth),
    );
    final preview = showSize
        ? Stack(
            fit: StackFit.expand,
            children: [
              thumb,
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ColoredBox(
                  color: const Color(0xCC000000),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      sizeLabel,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          )
        : thumb;
    final onTap = this.onTap;
    return Tooltip(
      message: showSize ? '${file.name} · $sizeLabel' : file.name,
      child: Semantics(
        button: onTap != null,
        label: label,
        hint: onTap == null ? null : s.openPhotoPreview,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          excludeFromSemantics: true,
          borderRadius: BorderRadius.circular(8),
          child: preview,
        ),
      ),
    );
  }
}

class _AllSecuredHero extends StatelessWidget {
  const _AllSecuredHero({required this.securedCount});

  final int securedCount;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return _HeroCard(
      gradient: _heroColors(
        context,
        const [Color(0xFFD8F3DC), Color(0xFFE8F5E9)],
        const [Color(0xFF1B3A2A), Color(0xFF163028)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.verified_outlined,
            size: 72,
            color: AppTheme.successGreen,
          ),
          const SizedBox(height: 16),
          Text(
            s.everythingSecured,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppTheme.successGreen,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            s.everythingSecuredBody(securedCount),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.75),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _WorkingHero extends StatelessWidget {
  const _WorkingHero({required this.status});

  final BackupStatus status;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final label = status.currentFileName ?? '…';
    final progress = status.progress.clamp(0.0, 1.0);
    return _HeroCard(
      gradient: _heroColors(
        context,
        const [Color(0xFFD8E2DC), Color(0xFFE8F1F2)],
        const [Color(0xFF243038), Color(0xFF1C2830)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 140,
            height: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 130,
                  height: 130,
                  child: CircularProgressIndicator(
                    value: status.total > 0 ? progress : null,
                    strokeWidth: 8,
                    color: AppTheme.workingBlue,
                    backgroundColor: AppTheme.workingBlue.withValues(
                      alpha: 0.15,
                    ),
                  ),
                ),
                Icon(
                  Icons.cloud_upload_rounded,
                  size: 56,
                  color: AppTheme.workingBlue.withValues(alpha: 0.95),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            s.backingUpRightNow,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.image_outlined,
                  size: 20,
                  color: AppTheme.workingBlue,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '${status.completed + status.failed} / ${status.total}'
            '${status.failed > 0 ? '  ·  ${status.failed}' : ''}',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.75),
            ),
          ),
          if (status.total > 0) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: AppTheme.foxOrange,
                backgroundColor: AppTheme.foxOrange.withValues(alpha: 0.15),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SuccessHero extends StatelessWidget {
  const _SuccessHero({required this.status});

  final BackupStatus status;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return _HeroCard(
      gradient: _heroColors(
        context,
        const [Color(0xFFD8F3DC), Color(0xFFB7E4C7)],
        const [Color(0xFF1B3A2A), Color(0xFF163028)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 140,
            height: 140,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const RadialGradient(
                colors: [Color(0xFF95D5B2), Color(0xFF2D6A4F)],
              ),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.successGreen.withValues(alpha: 0.35),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  AppBrand.current.markIcon,
                  size: 72,
                  color: Colors.white70,
                ),
                Positioned(
                  bottom: 28,
                  right: 28,
                  child: Icon(
                    Icons.check_circle,
                    size: 36,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            s.allSafeInTheDen,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppTheme.successGreen,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            s.allPhotosSafeMessage(status.completed),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.8),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            s.newPhotosShowAsPending,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontStyle: FontStyle.italic,
              color: scheme.onSurface.withValues(alpha: 0.6),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _FailedHero extends StatelessWidget {
  const _FailedHero({required this.status});

  final BackupStatus status;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return _HeroCard(
      gradient: _heroColors(
        context,
        const [Color(0xFFFFE5D9), Color(0xFFFFCAD4)],
        const [Color(0xFF3A2228), Color(0xFF332028)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 88,
            color: Color(0xFF9B2226),
          ),
          const SizedBox(height: 16),
          Text(
            s.almostFailedTitle,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: const Color(0xFF9B2226),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            localizeBackupError(s, status.message),
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          if (status.total > 0) ...[
            const SizedBox(height: 8),
            Text(
              s.uploadSummary(status.completed, status.failed, status.total),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.child,
    required this.gradient,
    this.expand = false,
  });

  final Widget child;
  final List<Color> gradient;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: double.infinity,
      clipBehavior: expand ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: child,
      ),
    );
    if (!expand) return card;
    return SizedBox(
      width: double.infinity,
      height: double.infinity,
      child: card,
    );
  }
}
