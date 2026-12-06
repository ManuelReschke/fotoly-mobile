import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api_config.dart';
import '../l10n/album_error_l10n.dart';
import '../l10n/app_strings.dart';
import '../l10n/l10n_scope.dart';
import '../l10n/user_error_l10n.dart';
import '../models/pixelfox_album.dart';
import '../services/album_service.dart';
import '../services/backup_service.dart';
import '../services/gallery_service.dart';
import '../widgets/album_cover.dart';
import '../widgets/album_editor_sheet.dart';
import '../widgets/branded_app_bar.dart';
import '../widgets/gallery_image.dart';
import 'album_detail_screen.dart';
import 'settings_screen.dart';

class AlbumsScreen extends StatefulWidget {
  const AlbumsScreen({super.key, this.imageBuilder});

  final GalleryImageBuilder? imageBuilder;

  @override
  State<AlbumsScreen> createState() => _AlbumsScreenState();
}

class _AlbumsScreenState extends State<AlbumsScreen> {
  AlbumListSort _sort = AlbumListSort.titleAscending;
  bool _showGrid = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AlbumService>().ensureLoaded();
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _maybeShowSnack(AlbumService albums) {
    final message = albums.snackMessage;
    if (message == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (albums.snackMessage != message) return;
      final s = context.l10nRead;
      _snack(localizeUserError(s, message, fallback: s.couldNotLoadAlbums));
      albums.clearSnack();
    });
  }

  void _openSettings() {
    final backup = context.read<BackupService>();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider<BackupService>.value(
          value: backup,
          child: const SettingsScreen(),
        ),
      ),
    );
  }

  Future<void> _create() async {
    final input = await showAlbumEditorSheet(context: context);
    if (!mounted || input == null) return;
    final s = context.l10nRead;
    try {
      await context.read<AlbumService>().create(input);
      _snack(s.albumCreated);
    } catch (e) {
      _snack(localizeAlbumError(s, e, fallback: s.albumSaveError));
    }
  }

  void _openAlbum(PixelfoxAlbum album) {
    final albums = context.read<AlbumService>();
    final gallery = context.read<GalleryService>();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MultiProvider(
          providers: [
            ChangeNotifierProvider<AlbumService>.value(value: albums),
            ChangeNotifierProvider<GalleryService>.value(value: gallery),
          ],
          child: AlbumDetailScreen(
            albumId: album.id,
            imageBuilder: widget.imageBuilder,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final albums = context.watch<AlbumService>();
    _maybeShowSnack(albums);
    return Scaffold(
      appBar: BrandedAppBar(
        title: s.albumsTitle,
        actions: [
          IconButton(
            tooltip: _showGrid ? s.albumsShowList : s.albumsShowGrid,
            icon: Icon(_showGrid ? Icons.view_list : Icons.grid_view),
            onPressed: () => setState(() => _showGrid = !_showGrid),
          ),
          PopupMenuButton<AlbumListSort>(
            tooltip: s.albumsSortTooltip,
            enabled: albums.loaded,
            icon: const Icon(Icons.sort),
            initialValue: _sort,
            onSelected: (sort) => setState(() => _sort = sort),
            itemBuilder: (_) => [
              for (final sort in AlbumListSort.values)
                CheckedPopupMenuItem(
                  value: sort,
                  checked: sort == _sort,
                  child: Text(_sortLabel(s, sort)),
                ),
            ],
          ),
          IconButton(
            tooltip: s.albumsRefreshTooltip,
            icon: const Icon(Icons.refresh),
            onPressed: albums.loading ? null : albums.refresh,
          ),
          IconButton(
            tooltip: s.settingsTooltip,
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('albums-create'),
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: Text(s.createAlbum),
      ),
      body: _body(context, albums),
    );
  }

  String _sortLabel(AppStrings s, AlbumListSort sort) => switch (sort) {
    AlbumListSort.titleAscending => s.albumsSortTitleAscending,
    AlbumListSort.titleDescending => s.albumsSortTitleDescending,
    AlbumListSort.newest => s.albumsSortNewest,
    AlbumListSort.oldest => s.albumsSortOldest,
    AlbumListSort.recentlyUpdated => s.albumsSortRecentlyUpdated,
    AlbumListSort.mostImages => s.albumsSortMostImages,
    AlbumListSort.fewestImages => s.albumsSortFewestImages,
  };

  Widget _body(BuildContext context, AlbumService albums) {
    final s = context.l10n;
    if (!albums.loaded) {
      if (albums.error != null && !albums.loading) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  localizeUserError(
                    s,
                    albums.error,
                    fallback: s.couldNotLoadAlbums,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: albums.refresh, child: Text(s.retry)),
              ],
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    final items = albums.albums.toList()..sort(_sort.compare);
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: albums.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.55,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.albumsEmptyTitle,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(s.albumsEmptyBody, textAlign: TextAlign.center),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: albums.refresh,
      child: _showGrid ? _albumGrid(items, s) : _albumList(items, s),
    );
  }

  Widget _albumList(List<PixelfoxAlbum> items, AppStrings s) {
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: items.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final album = items[index];
        return ListTile(
          key: ValueKey('album-${album.id}'),
          leading: _coverImage(album),
          title: Text(
            album.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(_albumDetails(album, s)),
          trailing: album.isNsfw
              ? Text(s.nsfwBadge, style: Theme.of(context).textTheme.labelSmall)
              : const Icon(Icons.chevron_right),
          onTap: () => _openAlbum(album),
        );
      },
    );
  }

  Widget _albumGrid(List<PixelfoxAlbum> items, AppStrings s) {
    const spacing = 8.0;
    const padding = EdgeInsets.fromLTRB(12, 12, 12, 88);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 280 ? 1 : 2;
        final tileWidth =
            (constraints.maxWidth -
                padding.horizontal -
                spacing * (columns - 1)) /
            columns;
        final theme = Theme.of(context);
        final textScaler = MediaQuery.textScalerOf(context);
        return GridView.builder(
          padding: padding,
          physics: const AlwaysScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            mainAxisExtent: tileWidth + textScaler.scale(44),
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final album = items[index];
            final details = _albumDetails(album, s);
            return Card(
              key: ValueKey('album-${album.id}'),
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openAlbum(album),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: _coverImage(album, size: tileWidth),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            album.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(
                            album.isNsfw
                                ? '$details · ${s.nsfwBadge}'
                                : details,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _albumDetails(PixelfoxAlbum album, AppStrings s) {
    final visibility = album.isPublic ? s.publicAlbum : s.privateAlbum;
    return '${s.imagesCount(album.imageCount)} · $visibility';
  }

  Widget _coverImage(PixelfoxAlbum album, {double size = 56}) {
    final raw = album.coverStableUrl;
    if (raw == null || raw.isEmpty) {
      return const Icon(Icons.photo_album_outlined);
    }
    final url = ApiConfig.absolute(raw)?.toString() ?? raw;
    final builder = widget.imageBuilder;
    if (builder != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox.square(
          dimension: size,
          child: builder(url: url, fit: BoxFit.cover),
        ),
      );
    }
    return AlbumCoverImage(url: url, size: size);
  }
}
