import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/app/theme/app_typography.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/core/constants/app_constants.dart';
import 'package:mymediascanner/core/utils/platform_utils.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/album_selection_provider.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/batch_analysis_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_health_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/selected_rip_album_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_view_mode_provider.dart';
import 'package:mymediascanner/presentation/providers/queue_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/batch_analysis_panel.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/batch_tag_editor_dialog.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/batch_tag_progress.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/playback_widgets.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/quality_widgets.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/queue_panel.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_card.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_detail_dialog.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_cover_thumb.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_health_filter_chips.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_health_widgets.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_access_notice.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_quality_report.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_table_view.dart';
import 'package:mymediascanner/presentation/widgets/empty_state.dart';
import 'package:mymediascanner/presentation/widgets/error_state.dart';
import 'package:mymediascanner/presentation/widgets/failure_snack_bar.dart';
import 'package:mymediascanner/presentation/widgets/loading_indicator.dart';
import 'package:mymediascanner/presentation/widgets/master_detail_layout.dart';

/// Displays all rip albums from the local FLAC library with search and scan.
class RipLibraryView extends ConsumerStatefulWidget {
  const RipLibraryView({super.key});

  @override
  ConsumerState<RipLibraryView> createState() => _RipLibraryViewState();
}

class _RipLibraryViewState extends ConsumerState<RipLibraryView> {
  String _searchQuery = '';
  final _searchController = TextEditingController();

  /// The album last clicked while auto play was on.
  String? _autoPlayAlbumId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onAlbumTap(BuildContext context, RipAlbum album) {
    final width = MediaQuery.sizeOf(context).width;
    final useDetailPanel = PlatformCapability.isDesktop &&
        width >= AppConstants.mediumBreakpoint;
    if (useDetailPanel) {
      ref.read(selectedRipAlbumProvider.notifier).select(album.id);
    } else {
      showDialog<void>(
        context: context,
        builder: (_) => RipAlbumDetailDialog(album: album),
      );
    }

    // Auto-play if toggle is on
    if (ref.read(playOnSelectProvider)) unawaited(_autoPlay(album));
  }

  Future<void> _autoPlay(RipAlbum album) async {
    _autoPlayAlbumId = album.id;
    // The table doesn't load the tracks of each album, so wait for them.
    final tracks = await ref.read(ripTracksProvider(album.id).future);
    if (!mounted || _autoPlayAlbumId != album.id || tracks.isEmpty) return;
    await ref.read(playbackActionProvider.notifier).playAlbum(
          album: album,
          tracks: tracks,
        );
  }

  @override
  Widget build(BuildContext context) {
    final albumsAsync = ref.watch(allRipAlbumsProvider);
    final scanState = ref.watch(ripScanNotifierProvider);
    final selectedAlbumId = ref.watch(selectedRipAlbumProvider);
    final viewMode = ref.watch(ripViewModeProvider);
    final isSelecting = ref.watch(isInSelectionModeProvider);
    final selectedIds = ref.watch(albumSelectionProvider);
    final healthMap = ref.watch(ripAlbumHealthMapProvider);
    final healthFilter = ref.watch(ripHealthFilterProvider);

    final masterContent = Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: SearchBar(
                  controller: _searchController,
                  hintText: 'Search by artist or album...',
                  leading: const Icon(Icons.search),
                  onChanged: (query) {
                    setState(() {
                      _searchQuery = query.toLowerCase();
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: scanState.status == RipScanStatus.scanning
                    ? null
                    : () => _startScan(ref),
                icon: scanState.status == RipScanStatus.scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(scanState.status == RipScanStatus.scanning
                    ? 'Scanning...'
                    : 'Scan Library'),
              ),
              const SizedBox(width: 8),
              if (!isSelecting)
                _AnalyseAllButton(),
              if (!isSelecting)
                const SizedBox(width: 8),
              SegmentedButton<RipViewMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: RipViewMode.grid,
                    icon: Icon(Icons.grid_view, size: 18),
                  ),
                  ButtonSegment(
                    value: RipViewMode.table,
                    icon: Icon(Icons.table_rows, size: 18),
                  ),
                ],
                selected: {viewMode},
                onSelectionChanged: (selection) {
                  ref
                      .read(ripViewModeProvider.notifier)
                      .setMode(selection.first);
                },
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Auto Play',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_circle_outline, size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    SizedBox(
                      height: 24,
                      child: Switch(
                        value: ref.watch(playOnSelectProvider),
                        onChanged: (_) => ref
                            .read(playOnSelectProvider.notifier)
                            .toggle(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: RipHealthFilterChips(),
        ),
        if (scanState.status == RipScanStatus.scanning)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: LinearProgressIndicator(
              value: scanState.totalDirectories > 0
                  ? scanState.albumsScanned / scanState.totalDirectories
                  : null,
            ),
          ),
        // Selection toolbar — appears when at least one album is selected
        if (isSelecting)
          _SelectionToolbar(
            selectedIds: selectedIds,
            onSelectAll: () {
              final albums =
                  albumsAsync.whenOrNull(data: (a) => a) ?? [];
              ref
                  .read(albumSelectionProvider.notifier)
                  .selectAll(albums.map((a) => a.id).toList());
            },
            onAnalyseQuality: () async {
              if (!await retryRipLibraryAccess(context, ref)) return;
              ref
                  .read(batchAnalysisProvider.notifier)
                  .queueAlbums(selectedIds.toList());
              unawaited(
                  ref.read(batchAnalysisProvider.notifier).startAnalysis());
              ref.read(albumSelectionProvider.notifier).clear();
            },
            onEditTags: () {
              final allAlbums = albumsAsync.whenOrNull(data: (a) => a) ?? [];
              showDialog<void>(
                context: context,
                builder: (_) => BatchTagEditorDialog(
                  selectedAlbumIds: selectedIds,
                  albums: allAlbums,
                ),
              );
            },
            onCancel: () =>
                ref.read(albumSelectionProvider.notifier).clear(),
          ),
        const BatchTagProgress(),
        // Batch analysis progress panel
        const BatchAnalysisPanel(),
        Expanded(
          child: albumsAsync.when(
            loading: () => const LoadingIndicator(),
            error: (e, _) => ErrorState(
              message: e.toString(),
              onRetry: () => ref.invalidate(allRipAlbumsProvider),
            ),
            data: (albums) {
              var filtered = _searchQuery.isEmpty
                  ? albums
                  : albums.where((a) {
                      final artist = (a.artist ?? '').toLowerCase();
                      final title = (a.albumTitle ?? '').toLowerCase();
                      return artist.contains(_searchQuery) ||
                          title.contains(_searchQuery);
                    }).toList();
              if (healthFilter != RipHealthFilter.all) {
                filtered = filtered
                    .where((a) => healthFilter
                        .matches(ripAlbumHealthOf(healthMap, a.id)))
                    .toList();
              }

              if (filtered.isEmpty) {
                return EmptyState(
                  message: albums.isNotEmpty
                      ? 'No albums match the current filter.'
                      : 'No rip albums found. Use "Scan Library" to discover FLAC rips.',
                  icon: Icons.album_outlined,
                );
              }

              if (viewMode == RipViewMode.table) {
                return RipTableView(
                  albums: filtered,
                  onAlbumTap: (album) => _onAlbumTap(context, album),
                );
              }

              return GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 420,
                  mainAxisExtent: 208,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                ),
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final album = filtered[index];
                  return RipAlbumCard(
                    album: album,
                    onTap: () {
                      if (isSelecting) {
                        ref
                            .read(albumSelectionProvider.notifier)
                            .toggle(album.id);
                      } else {
                        _onAlbumTap(context, album);
                      }
                    },
                    onLongPress: () => ref
                        .read(albumSelectionProvider.notifier)
                        .toggle(album.id),
                    isSelected: selectedIds.contains(album.id),
                    showCheckbox: isSelecting,
                  );
                },
              );
            },
          ),
        ),
      ],
    );

    // Build detail panel from selected album
    Widget? detailPanel;
    if (selectedAlbumId != null) {
      final allAlbums = albumsAsync.whenOrNull(data: (a) => a) ?? [];
      final selectedAlbum =
          allAlbums.where((a) => a.id == selectedAlbumId).firstOrNull;
      if (selectedAlbum != null) {
        // Keyed, so that nothing typed for one album carries over to the
        // next.
        detailPanel = _RipAlbumDetailPanel(
          key: ValueKey(selectedAlbum.id),
          album: selectedAlbum,
        );
      }
    }

    final showQueue = ref.watch(queueVisibleProvider);
    return Row(
      children: [
        Expanded(
          child: MasterDetailLayout(
            master: masterContent,
            detail: detailPanel,
          ),
        ),
        if (showQueue) const QueuePanel(),
      ],
    );
  }

  Future<void> _startScan(WidgetRef ref) async {
    final path = ref.read(ripLibraryPathProvider).value;
    if (path == null || path.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Set the FLAC library path in Settings before scanning.'),
        ),
      );
      return;
    }
    // An unreadable folder scans as an empty one, so check first.
    if (!await retryRipLibraryAccess(context, ref)) return;
    unawaited(ref.read(ripScanNotifierProvider.notifier).startScan(path));
  }
}

class _AnalyseAllButton extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batchState = ref.watch(batchAnalysisProvider);
    final isRunning = batchState.status == BatchStatus.running;

    return FilledButton.tonal(
      onPressed: isRunning ? null : () => _analyseAll(context, ref),
      child: const Text('Analyse All'),
    );
  }

  Future<void> _analyseAll(BuildContext context, WidgetRef ref) async {
    if (!await retryRipLibraryAccess(context, ref)) return;
    final dao = ref.read(ripLibraryDaoProvider);
    final ids = await dao.getUnanalysedAlbumIds();

    if (!context.mounted) return;

    if (ids.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All albums already analysed')),
      );
      return;
    }

    ref.read(batchAnalysisProvider.notifier).queueAlbums(ids);
    unawaited(ref.read(batchAnalysisProvider.notifier).startAnalysis());
  }
}

/// Toolbar shown when one or more albums are selected.
class _SelectionToolbar extends StatelessWidget {
  const _SelectionToolbar({
    required this.selectedIds,
    required this.onSelectAll,
    required this.onAnalyseQuality,
    required this.onEditTags,
    required this.onCancel,
  });

  final Set<String> selectedIds;
  final VoidCallback onSelectAll;
  final VoidCallback onAnalyseQuality;
  final VoidCallback onEditTags;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = selectedIds.length;

    return Container(
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Text(
            '$count selected',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: count > 0 ? onAnalyseQuality : null,
            icon: const Icon(Icons.analytics_outlined, size: 16),
            label: const Text('Analyse Quality'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: count > 0 ? onEditTags : null,
            icon: const Icon(Icons.label_outline, size: 16),
            label: const Text('Edit Tags'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onSelectAll,
            child: const Text('Select All'),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            tooltip: 'Cancel selection',
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

/// Embedded rip album detail for the master-detail side panel.
class _RipAlbumDetailPanel extends ConsumerStatefulWidget {
  const _RipAlbumDetailPanel({super.key, required this.album});

  final RipAlbum album;

  @override
  ConsumerState<_RipAlbumDetailPanel> createState() =>
      _RipAlbumDetailPanelState();
}

class _RipAlbumDetailPanelState extends ConsumerState<_RipAlbumDetailPanel> {
  bool _editing = false;
  bool _saving = false;

  /// The details last filled in or saved. Null after a failed save, which can
  /// leave the library and the files with different ones.
  String? _oldArtist;
  String? _oldAlbumTitle;
  late TextEditingController _artistController;
  late TextEditingController _albumTitleController;
  final Map<String, TextEditingController> _trackTitleControllers = {};
  final Map<String, TextEditingController> _tagControllers = {};

  /// The value each of [_tagControllers] was last filled in or saved with.
  final Map<String, String> _oldTags = {};

  @override
  void initState() {
    super.initState();
    _oldArtist = widget.album.artist ?? '';
    _oldAlbumTitle = widget.album.albumTitle ?? '';
    _artistController = TextEditingController(text: _oldArtist);
    _albumTitleController = TextEditingController(text: _oldAlbumTitle);
  }

  @override
  void dispose() {
    _artistController.dispose();
    _albumTitleController.dispose();
    for (final c in _trackTitleControllers.values) {
      c.dispose();
    }
    for (final c in _tagControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _trackController(RipTrack track) {
    return _trackTitleControllers.putIfAbsent(
      track.id,
      () => TextEditingController(text: track.title ?? ''),
    );
  }

  Future<void> _save(List<RipTrack> tracks) async {
    // Not ref or context: selecting another album replaces this panel, and
    // the rest still has to be saved.
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final colours = Theme.of(context).colorScheme;
    final notifier = ref.read(ripMetadataEditNotifierProvider.notifier);
    final writer = ref.read(metaflacWriterProvider);

    final newArtist = _artistController.text.trim();
    final newAlbumTitle = _albumTitleController.text.trim();
    final artistChanged = newArtist != _oldArtist;
    final albumTitleChanged = newAlbumTitle != _oldAlbumTitle;
    final errors = <String>[];
    setState(() => _saving = true);

    if (artistChanged || albumTitleChanged) {
      final error = await notifier.saveAlbumMetadata(
        album: widget.album,
        tracks: tracks,
        artist: artistChanged ? newArtist : null,
        albumTitle: albumTitleChanged ? newAlbumTitle : null,
      );
      if (error == null) {
        _oldArtist = newArtist;
        _oldAlbumTitle = newAlbumTitle;
      } else {
        errors.add(error);
        if (artistChanged) _oldArtist = null;
        if (albumTitleChanged) _oldAlbumTitle = null;
      }
    }

    for (final track in tracks) {
      // Title change
      final titleCtrl = _trackTitleControllers[track.id];
      if (titleCtrl != null) {
        final newTitle = titleCtrl.text.trim();
        final oldTitle = track.title ?? '';
        if (newTitle != oldTitle) {
          final error = await notifier.saveTrackTitle(
            track: track,
            title: newTitle.isEmpty ? null : newTitle,
          );
          if (error != null) errors.add(error);
        }
      }

      // Other tag changes via metaflac
      if (track.filePath.toLowerCase().endsWith('.flac')) {
        final changedTags = <String, String>{};
        final removedTags = <String>[];

        for (final entry in _tagControllers.entries) {
          if (!entry.key.startsWith('${track.id}:')) continue;
          final tagKey = entry.key.substring(track.id.length + 1);
          if (tagKey == 'TITLE') continue;
          final newValue = entry.value.text.trim();
          final oldValue = _oldTags[entry.key];
          if (newValue != oldValue) {
            if (newValue.isEmpty) {
              removedTags.add(tagKey);
            } else {
              changedTags[tagKey] = newValue;
            }
          }
        }

        try {
          if (changedTags.isNotEmpty) {
            await writer.setTags(track.filePath, changedTags);
            for (final MapEntry(:key, :value) in changedTags.entries) {
              _oldTags['${track.id}:$key'] = value;
            }
          }
          for (final key in removedTags) {
            await writer.removeTag(track.filePath, key);
            _oldTags['${track.id}:$key'] = '';
          }
        } catch (e) {
          errors.add('Error writing tags: $e');
        } finally {
          if (changedTags.isNotEmpty || removedTags.isNotEmpty) {
            container.invalidate(trackRawTagsProvider(track.filePath));
          }
        }
      }
    }

    if (errors.isNotEmpty) {
      final more = errors.length - 1;
      messenger.showSnackBar(
        failureSnackBar(
          colours,
          more == 0 ? errors.first : '${errors.first}\n(and $more more)',
        ),
      );
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _editing = errors.isNotEmpty;
      });
    }
  }

  /// Fills the fields afresh, as a rescan may have changed the album since
  /// they were last filled.
  void _startEditing() {
    _discard();
    setState(() => _editing = true);
  }

  void _discard() {
    _artistController.text = _oldArtist = widget.album.artist ?? '';
    _albumTitleController.text = _oldAlbumTitle = widget.album.albumTitle ?? '';
    // Dispose track-title controllers before clearing — `clear()` alone
    // drops references and leaks the controllers, which still hold focus
    // nodes and live `TextField` listeners. The State's own `dispose()`
    // catches them on widget teardown but Discard is meant to be an
    // in-place reset, so the leak persists for the lifetime of the
    // screen.
    for (final c in _trackTitleControllers.values) {
      c.dispose();
    }
    _trackTitleControllers.clear();
    for (final c in _tagControllers.values) {
      c.dispose();
    }
    _tagControllers.clear();
    _oldTags.clear();
    setState(() => _editing = false);
  }

  Widget _sectionLabel(BuildContext context, String text) => Text(
        text,
        style: AppTypography.monoLabel(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 9.5,
          letterSpacing: 1.5,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tracksAsync = ref.watch(ripTracksProvider(widget.album.id));
    final editState = ref.watch(ripMetadataEditNotifierProvider);
    final isSaving =
        _saving || editState.status == RipMetadataEditStatus.saving;
    final theme = Theme.of(context);
    final tracks = tracksAsync.whenOrNull(data: (t) => t) ?? <RipTrack>[];
    final healthMap = ref.watch(ripAlbumHealthMapProvider);
    final health = ripAlbumHealthOf(healthMap, widget.album.id);
    final arVerified =
        tracks.where((t) => t.accurateRipStatus == 'verified').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Toolbar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          color: theme.colorScheme.surfaceContainerHigh,
          child: _editing
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _artistController,
                      decoration: const InputDecoration(
                        labelText: 'Artist',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _albumTitleController,
                      decoration: const InputDecoration(
                        labelText: 'Album Title',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: isSaving ? null : _discard,
                          child: const Text('Discard'),
                        ),
                        const SizedBox(width: 8),
                        isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              )
                            : FilledButton(
                                onPressed: () {
                                  final tracks = ref
                                      .read(ripTracksProvider(widget.album.id))
                                      .value ?? [];
                                  _save(tracks);
                                },
                                child: const Text('Save Changes'),
                              ),
                      ],
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RipCoverThumb(
                        coverPath: widget.album.coverPath, size: 76),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (widget.album.artist ?? 'UNKNOWN ARTIST')
                                .toUpperCase(),
                            style: AppTypography.monoLabel(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 9,
                              letterSpacing: 1.4,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            widget.album.albumTitle ?? 'Unknown Album',
                            style: AppTypography.displayTitle(
                              color: theme.colorScheme.onSurface,
                              fontSize: 20,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 9),
                          RipStatusPill(
                            health: health,
                            detail: tracks.isEmpty
                                ? null
                                : 'AR $arVerified/${tracks.length}',
                          ),
                        ],
                      ),
                    ),
                    PlayAlbumButton(album: widget.album),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 20),
                      tooltip: 'Edit metadata',
                      onPressed: _startEditing,
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      tooltip: 'Close panel',
                      onPressed: () =>
                          ref.read(selectedRipAlbumProvider.notifier).clear(),
                    ),
                  ],
                ),
        ),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  child: Text(
                    widget.album.libraryPath,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 8),
                // Quality analysis
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: QualityAnalysisSection(albumId: widget.album.id),
                ),
                const SizedBox(height: 12),
                // Playback controls (visible when this album is playing)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: InlinePlayerControls(album: widget.album),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel(context, 'QUALITY REPORT'),
                      const SizedBox(height: 8),
                      RipQualityReport(tracks: tracks),
                      const SizedBox(height: 14),
                      _sectionLabel(context, 'SOURCE'),
                      const SizedBox(height: 8),
                      RipSourceSection(album: widget.album, tracks: tracks),
                    ],
                  ),
                ),
                // Track listing
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _sectionLabel(context, 'TRACKS'),
                ),
                const SizedBox(height: 4),
                tracksAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(24),
                    child: LoadingIndicator(),
                  ),
                  error: (e, _) => ErrorState(
                    message: 'Error: $e',
                    onRetry: () =>
                        ref.invalidate(ripTracksProvider(widget.album.id)),
                  ),
                  data: (tracks) {
                    if (tracks.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No tracks found.')),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: tracks.length,
                      itemBuilder: (context, index) {
                        final track = tracks[index];
                        if (_editing) {
                          return _EditableTrackTileInline(
                            track: track,
                            titleController: _trackController(track),
                            tagControllers: _tagControllers,
                            oldTags: _oldTags,
                          );
                        }
                        final nowPlaying = ref.watch(nowPlayingProvider);
                        final currentIdx =
                            ref.watch(currentTrackIndexProvider).value;
                        final isThisTrackPlaying =
                            nowPlaying.album?.id == track.ripAlbumId &&
                                currentIdx == index;
                        final isVerified =
                            track.accurateRipStatus == 'verified';
                        final numberLabel = track.discNumber > 1
                            ? '${track.discNumber}-'
                                '${track.trackNumber.toString().padLeft(2, '0')}'
                            : track.trackNumber.toString().padLeft(2, '0');
                        return Material(
                          color: isThisTrackPlaying
                              ? theme.colorScheme.primary
                                  .withValues(alpha: 0.10)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () {
                              if (!ref.read(playOnSelectProvider)) return;
                              final np = ref.read(nowPlayingProvider);
                              final actions =
                                  ref.read(playbackActionProvider.notifier);
                              if (np.album?.id == widget.album.id) {
                                actions.seekToIndex(index);
                              } else {
                                actions.playAlbum(
                                  album: widget.album,
                                  tracks: tracks,
                                  startIndex: index,
                                );
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 8),
                              child: Row(
                                children: [
                                  isThisTrackPlaying
                                      ? Icon(Icons.volume_up,
                                          color: accentTextColour(context),
                                          size: 16)
                                      : QualityIcon(track: track),
                                  const SizedBox(width: 10),
                                  Text(
                                    numberLabel,
                                    style: AppTypography.monoLabel(
                                      color: isThisTrackPlaying
                                          ? accentTextColour(context)
                                          : theme.colorScheme.onSurfaceVariant,
                                      fontSize: 10,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      track.title ??
                                          'Track ${track.trackNumber}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        fontStyle: track.title == null
                                            ? FontStyle.italic
                                            : null,
                                        color: isThisTrackPlaying
                                            ? accentTextColour(context)
                                            : (track.title == null
                                                ? theme
                                                    .colorScheme.onSurfaceVariant
                                                : null),
                                      ),
                                    ),
                                  ),
                                  if (isVerified &&
                                      track.accurateRipConfidence !=
                                          null) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      'AR ${track.accurateRipConfidence}',
                                      style: AppTypography.monoLabel(
                                        color: theme.colorScheme.onSurfaceVariant,
                                        fontSize: 9,
                                        letterSpacing: 0.2,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Text(
                                    formatPlaybackDurationMs(
                                        track.durationMs),
                                    style: AppTypography.monoLabel(
                                      color: isThisTrackPlaying
                                          ? accentTextColour(context)
                                          : theme
                                              .colorScheme.onSurfaceVariant,
                                      fontSize: 10,
                                      letterSpacing: 0.2,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Expandable track tile for the inline panel, showing all tags for editing.
class _EditableTrackTileInline extends ConsumerStatefulWidget {
  const _EditableTrackTileInline({
    required this.track,
    required this.titleController,
    required this.tagControllers,
    required this.oldTags,
  });

  final RipTrack track;
  final TextEditingController titleController;
  final Map<String, TextEditingController> tagControllers;

  /// What each of [tagControllers] was filled in with, by the same key.
  final Map<String, String> oldTags;

  @override
  ConsumerState<_EditableTrackTileInline> createState() =>
      _EditableTrackTileInlineState();
}

class _EditableTrackTileInlineState
    extends ConsumerState<_EditableTrackTileInline> {
  bool _expanded = false;

  static const _alwaysShowTags = [
    'TITLE', 'ARTIST', 'ALBUMARTIST', 'ALBUM', 'TRACKNUMBER', 'DISCNUMBER',
    'GENRE', 'DATE', 'BPM', 'COMPOSER', 'PERFORMER',
  ];

  static const _displayOrder = [
    'TITLE', 'ARTIST', 'ALBUMARTIST', 'ALBUM', 'TRACKNUMBER', 'DISCNUMBER',
    'GENRE', 'DATE', 'BPM', 'COMPOSER', 'PERFORMER', 'COMMENT',
    'TOTALTRACKS', 'TOTALDISCS', 'BARCODE', 'ISRC', 'LYRICS',
  ];

  static const _tagLabels = {
    'TITLE': 'Title', 'ARTIST': 'Artist', 'ALBUMARTIST': 'Album Artist',
    'ALBUM': 'Album', 'TRACKNUMBER': 'Track Number',
    'DISCNUMBER': 'Disc Number', 'GENRE': 'Genre', 'DATE': 'Date',
    'BPM': 'BPM', 'COMPOSER': 'Composer', 'PERFORMER': 'Performer',
    'COMMENT': 'Comment', 'TOTALTRACKS': 'Total Tracks',
    'TOTALDISCS': 'Total Discs', 'BARCODE': 'Barcode', 'ISRC': 'ISRC',
    'LYRICS': 'Lyrics',
  };

  TextEditingController _controllerForTag(
      String tagKey, Map<String, String> rawTags) {
    final compositeKey = '${widget.track.id}:$tagKey';
    return widget.tagControllers.putIfAbsent(
      compositeKey,
      () => TextEditingController(
          text: widget.oldTags[compositeKey] = rawTags[tagKey] ?? ''),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rawTagsAsync =
        ref.watch(trackRawTagsProvider(widget.track.filePath));

    return Card(
      color: colors.surfaceContainerHigh,
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: QualityIcon(track: widget.track),
            title: TextFormField(
              controller: widget.titleController,
              decoration: InputDecoration(
                labelText: 'Track ${widget.track.trackNumber} — Title',
                isDense: true,
                border: const UnderlineInputBorder(),
              ),
            ),
            trailing: IconButton(
              icon: Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 20,
              ),
              tooltip: _expanded ? 'Show less' : 'Show all tags',
              onPressed: () => setState(() => _expanded = !_expanded),
            ),
          ),
          if (_expanded)
            rawTagsAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                  child: SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
              error: (e, _) => Padding(
                padding: const EdgeInsets.all(12),
                child: Text('Could not read tags: $e',
                    style: theme.textTheme.bodySmall),
              ),
              data: (rawTags) {
                final orderedKeys = <String>[];
                // Always show common tags even when empty
                for (final key in _alwaysShowTags) {
                  orderedKeys.add(key);
                }
                // Add remaining display-order tags if present in file
                for (final key in _displayOrder) {
                  if (!orderedKeys.contains(key) &&
                      rawTags.containsKey(key)) {
                    orderedKeys.add(key);
                  }
                }
                for (final key in rawTags.keys) {
                  if (!orderedKeys.contains(key)) orderedKeys.add(key);
                }
                orderedKeys.remove('TITLE');

                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Column(
                    children: [
                      for (final key in orderedKeys)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TextFormField(
                            controller: _controllerForTag(key, rawTags),
                            decoration: InputDecoration(
                              labelText: _tagLabels[key] ?? key,
                              isDense: true,
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                      if (orderedKeys.isEmpty)
                        Text(
                          'No additional tags found in file.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
