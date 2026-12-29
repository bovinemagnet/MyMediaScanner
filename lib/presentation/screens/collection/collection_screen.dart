import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mymediascanner/core/utils/platform_utils.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/usecases/delete_media_item_usecase.dart';
import 'package:mymediascanner/domain/usecases/export_collection_usecase.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/insights_export_provider.dart';
import 'package:mymediascanner/presentation/providers/loan_provider.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/fill_missing_covers_dialog.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/filter_bar.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/media_item_card.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/sort_selector.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/shelf_picker_dialog.dart';
import 'package:mymediascanner/presentation/screens/item_detail/widgets/borrower_picker_dialog.dart';
import 'package:mymediascanner/presentation/providers/collection_view_mode_provider.dart';
import 'package:mymediascanner/presentation/providers/selected_item_provider.dart';
import 'package:mymediascanner/presentation/providers/series_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/collection_detail_panel.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/collection_table_view.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/view_mode_toggle.dart';
import 'package:mymediascanner/presentation/widgets/context_menu_actions.dart';
import 'package:mymediascanner/presentation/widgets/delete_item_confirmation.dart';
import 'package:mymediascanner/presentation/widgets/desktop_context_menu.dart';
import 'package:mymediascanner/presentation/widgets/gradient_button.dart';
import 'package:mymediascanner/presentation/widgets/screen_header.dart';
import 'package:mymediascanner/presentation/widgets/desktop_shortcuts.dart';
import 'package:mymediascanner/presentation/widgets/empty_state.dart';
import 'package:mymediascanner/presentation/widgets/error_state.dart';
import 'package:mymediascanner/presentation/widgets/loading_indicator.dart';
import 'package:mymediascanner/presentation/widgets/master_detail_layout.dart';

class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key});

  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  final _searchFocusNode = FocusNode();
  final _searchController = TextEditingController();

  /// Each search change rebuilds the collection query, so wait for
  /// typing to pause rather than querying on every keystroke.
  static const _searchDebounce = Duration(milliseconds: 300);
  Timer? _searchTimer;

  @override
  void initState() {
    super.initState();
    // The search text can change without typing, e.g. from a saved search.
    ref.listenManual(
      collectionFilterProvider.select((filter) => filter.search ?? ''),
      (_, search) {
        if (search == _searchController.text) return;
        _searchTimer?.cancel();
        _searchController.text = search;
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onItemTap(BuildContext context, String itemId) {
    final width = MediaQuery.sizeOf(context).width;
    final useDetailPanel = PlatformCapability.isDesktop && width >= 900;
    if (useDetailPanel) {
      ref.read(selectedItemProvider.notifier).select(itemId);
    } else {
      context.go('/collection/item/$itemId');
    }
  }

  @override
  Widget build(BuildContext context) {
    final collectionAsync = ref.watch(collectionProvider);
    final ownsItems = ref.watch(ownedItemsProvider
        .select((items) => items.value?.isNotEmpty ?? false));
    final lentIds = ref.watch(lentItemIdsProvider).value ?? <String>{};
    final rippedIds = ref.watch(rippedItemIdsProvider).value ?? <String>{};
    final selectedId = ref.watch(selectedItemProvider);
    final viewMode = ref.watch(collectionViewModeProvider);
    final filter = ref.watch(collectionFilterProvider);
    final isDesktop = PlatformCapability.isDesktop;

    final masterContent = Column(
      children: [
        if (isDesktop)
          ScreenHeader(
            title: 'Library',
            subtitle: 'Managing your media collection.',
            actions: [
              const ViewModeToggle(),
              IconButton(
                icon: const Icon(Icons.image_search),
                tooltip: 'Fetch missing covers',
                onPressed: () => showFillMissingCoversDialog(context, ref),
              ),
              IconButton(
                icon: const Icon(Icons.download),
                tooltip: 'Export collection',
                onPressed: () => _showExportDialog(context, ref),
              ),
              IconButton(
                icon: const Icon(Icons.bar_chart),
                tooltip: 'Collection Statistics',
                onPressed: () => context.go('/collection/statistics'),
              ),
              const SortSelector(),
              const SizedBox(width: 8),
              GradientButton(
                onPressed: () => context.go('/scan'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 18),
                    SizedBox(width: 6),
                    Text('Add Media'),
                  ],
                ),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SearchBar(
            controller: _searchController,
            focusNode: _searchFocusNode,
            hintText: 'Search collection...',
            leading: const Icon(Icons.search),
            onChanged: (query) {
              _searchTimer?.cancel();
              _searchTimer = Timer(
                _searchDebounce,
                () => ref
                    .read(collectionFilterProvider.notifier)
                    .setSearch(query),
              );
            },
          ),
        ),
        if (!isDesktop)
          const PreferredSize(
            preferredSize: Size.fromHeight(56),
            child: FilterBar(),
          ),
        if (isDesktop)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: FilterBar(),
          ),
        Expanded(
          child: collectionAsync.when(
            loading: () => const LoadingIndicator(),
            error: (e, _) => ErrorState(
              message: e.toString(),
              onRetry: () => ref.invalidate(collectionProvider),
            ),
            data: (items) {
              if (items.isEmpty) {
                if (ownsItems) {
                  return const EmptyState(
                    message: 'Nothing matches your search or filters.',
                    icon: Icons.search_off,
                  );
                }
                return const EmptyState(
                  message: 'No items yet. Scan a barcode to get started!',
                  icon: Icons.library_music_outlined,
                );
              }
              if (isDesktop && viewMode == CollectionViewMode.table) {
                return CollectionTableView(
                  items: items,
                  lentIds: lentIds,
                  rippedIds: rippedIds,
                  onItemTap: (id) => _onItemTap(context, id),
                  onDeleteItem: (id) => _confirmDeleteItem(context, ref, id),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  childAspectRatio: 0.65,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return MediaItemCard(
                    item: item,
                    isLent: lentIds.contains(item.id),
                    isRipped: rippedIds.contains(item.id),
                    onTap: () => _onItemTap(context, item.id),
                    contextMenuActions: isDesktop
                        ? _buildItemContextActions(context, ref, item)
                        : const [],
                  );
                },
              );
            },
          ),
        ),
      ],
    );

    return NotificationListener<SearchFocusNotification>(
      onNotification: (_) {
        _searchFocusNode.requestFocus();
        return true;
      },
      child: Scaffold(
        appBar: isDesktop
            ? null
            : AppBar(
                title: const Text('Library'),
                // The secondary actions live in an overflow menu: five
                // IconButtons plus the SortSelector overflowed
                // AppBar.actions by 57px on a 411dp phone and squeezed the
                // title out of the toolbar entirely.
                actions: [
                  IconButton(
                    icon: const Icon(Icons.shelves),
                    tooltip: 'Shelves',
                    onPressed: () => context.go('/shelves'),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.favorite,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    tooltip: 'Wishlist',
                    onPressed: () => context.go('/wishlist'),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    onSelected: (value) {
                      final notifier =
                          ref.read(collectionFilterProvider.notifier);
                      switch (value) {
                        case 'direction':
                          notifier.setSort(
                            filter.sortBy ?? 'dateAdded',
                            ascending: !filter.ascending,
                          );
                        case 'covers':
                          showFillMissingCoversDialog(context, ref);
                        case 'export':
                          _showExportDialog(context, ref);
                        case 'statistics':
                          context.go('/collection/statistics');
                        default:
                          if (value.startsWith('sort:')) {
                            notifier.setSort(value.substring(5));
                          }
                      }
                    },
                    itemBuilder: (_) => [
                      for (final entry in SortSelector.options.entries)
                        PopupMenuItem(
                          value: 'sort:${entry.key}',
                          child: ListTile(
                            leading: Icon(
                              (filter.sortBy ?? 'dateAdded') == entry.key
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                            ),
                            title: Text('Sort by ${entry.value}'),
                          ),
                        ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'direction',
                        child: ListTile(
                          leading: Icon(filter.ascending
                              ? Icons.arrow_upward
                              : Icons.arrow_downward),
                          title:
                              Text(filter.ascending ? 'Ascending' : 'Descending'),
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'covers',
                        child: ListTile(
                          leading: Icon(Icons.image_search),
                          title: Text('Fetch missing covers'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'export',
                        child: ListTile(
                          leading: Icon(Icons.download),
                          title: Text('Export collection'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'statistics',
                        child: ListTile(
                          leading: Icon(Icons.bar_chart),
                          title: Text('Statistics'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
        body: MasterDetailLayout(
          master: masterContent,
          detail: selectedId != null
              ? CollectionDetailPanel(itemId: selectedId)
              : null,
        ),
      ),
    );
  }

  List<ContextMenuAction> _buildItemContextActions(
    BuildContext context,
    WidgetRef ref,
    MediaItem item,
  ) {
    return ContextMenuActions.forMediaItem(
      onEdit: () => context.go('/collection/item/${item.id}/edit'),
      onDelete: () => _confirmDeleteItem(context, ref, item.id),
      onAddToShelf: () => showDialog<void>(
        context: context,
        builder: (_) => ShelfPickerDialog(mediaItemId: item.id),
      ),
      onLend: () => showDialog<void>(
        context: context,
        builder: (_) => BorrowerPickerDialog(mediaItemId: item.id),
      ),
      onRefreshMetadata: () => _refreshItemMetadata(context, ref, item),
    );
  }

  Future<void> _confirmDeleteItem(
    BuildContext context,
    WidgetRef ref,
    String itemId,
  ) async {
    final confirmed = await showDeleteItemConfirmation(context);
    if (!confirmed) return;
    await DeleteMediaItemUseCase(
      repository: ref.read(mediaItemRepositoryProvider),
    ).execute(itemId);
  }

  Future<void> _refreshItemMetadata(
    BuildContext context,
    WidgetRef ref,
    MediaItem item,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Refreshing metadata\u2026')),
    );
    try {
      final refreshed =
          await ref.read(refreshMetadataUseCaseProvider).execute(item);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              identical(refreshed, item)
                  ? 'No matching metadata found'
                  : 'Metadata refreshed',
            ),
          ),
        );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Failed to refresh metadata: $e')),
        );
    }
  }

  void _showExportDialog(BuildContext context, WidgetRef ref) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Export Collection'),
        content: const Text('Choose a format to export your collection.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              _exportCollection(context, ref, ExportFormat.csv);
            },
            child: const Text('Export as CSV'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              _exportCollection(context, ref, ExportFormat.json);
            },
            child: const Text('Export as JSON'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportCollection(
    BuildContext context,
    WidgetRef ref,
    ExportFormat format,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final filePath = await ref
        .read(insightsExportProvider.notifier)
        .export(format);

    // If the widget unmounted during the export (user navigated away),
    // skip touching `ref` — reading providers after dispose throws.
    if (!mounted) return;

    if (filePath != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Collection exported to $filePath'),
          duration: const Duration(seconds: 5),
        ),
      );
    } else {
      final error = ref.read(insightsExportProvider).error ?? 'Unknown error';
      messenger.showSnackBar(
        SnackBar(
          content: Text('Export failed: $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
}
