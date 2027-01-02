// Current-value lookup section for the item detail screen.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mymediascanner/app/theme/app_media_colors.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/usecases/value_delta.dart';
import 'package:mymediascanner/presentation/providers/metadata_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';

/// Section that fetches a marketplace price for [item] on demand.
///
/// Currently supports music items with a stored `discogs_release_id`.
/// For other media types, the button is disabled. Persists the result
/// onto the item so the value appears in collection-wide analytics too.
class CurrentValueSection extends ConsumerStatefulWidget {
  const CurrentValueSection({super.key, required this.item});

  final MediaItem item;

  @override
  ConsumerState<CurrentValueSection> createState() =>
      _CurrentValueSectionState();
}

class _CurrentValueSectionState extends ConsumerState<CurrentValueSection> {
  bool _busy = false;
  String? _statusMessage;

  bool get _supported {
    if (widget.item.mediaType == MediaType.music) {
      return widget.item.extraMetadata.containsKey('discogs_release_id');
    }
    if (widget.item.mediaType == MediaType.game) {
      return widget.item.extraMetadata.containsKey('pricecharting_id') ||
          widget.item.barcode.isNotEmpty;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final formatter = NumberFormat.simpleCurrency();
    final api = ref.watch(discogsApiProvider);
    final priceChartingApi = ref.watch(priceChartingApiProvider);
    final apiConfigured = widget.item.mediaType == MediaType.game
        ? priceChartingApi != null
        : api != null;

    final currentValue = widget.item.currentValue;
    final stamp = widget.item.currentValueAsOf;

    return Container(
      key: const Key('current-value-section'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'CURRENT VALUE',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  currentValue != null
                      ? formatter.format(currentValue)
                      : 'Not yet fetched',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: currentValue != null
                        ? accentTextColour(context)
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (_busy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                OutlinedButton.icon(
                  onPressed:
                      _supported && apiConfigured ? _runLookup : null,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Look up'),
                ),
            ],
          ),
          if (stamp != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Checked ${_formatStamp(stamp)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          if (currentValue != null)
            _ValueDeltaBadge(
              pricePaid: widget.item.pricePaid,
              currentValue: currentValue,
            ),
          if (!_supported)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Current-value lookup is currently available for music '
                'items with a known Discogs release and game items with '
                'a UPC or PriceCharting product id.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else if (!apiConfigured)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                widget.item.mediaType == MediaType.game
                    ? 'Add a PriceCharting token in Settings → API '
                        'integrations to enable game current-value lookups.'
                    : 'Add a Discogs token in Settings → API integrations '
                        'to enable current-value lookups.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _statusMessage!,
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _runLookup() async {
    final item = widget.item;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final useCase = ref.read(lookupCurrentValueUseCaseProvider);
      final price = await useCase.execute(item);
      // Also when the user has left the page, which would otherwise show
      // the old value on their return.
      container.invalidate(mediaItemProvider(item.id));
      if (!mounted) return;
      setState(() {
        if (item.mediaType == MediaType.game) {
          _statusMessage = price == null
              ? 'No price found on PriceCharting. If this happens with '
                  'every game, check your token in Settings.'
              : 'Price from PriceCharting, in US dollars.';
        } else {
          _statusMessage = price == null
              ? 'No marketplace listings available.'
              : '${price.numForSale} listing(s) on Discogs.';
        }
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _formatStamp(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    return DateFormat.yMMMd().add_jm().format(dt);
  }
}

class _ValueDeltaBadge extends StatelessWidget {
  const _ValueDeltaBadge({
    required this.pricePaid,
    required this.currentValue,
  });

  final double? pricePaid;
  final double? currentValue;

  @override
  Widget build(BuildContext context) {
    final delta =
        computeValueDelta(pricePaid: pricePaid, currentValue: currentValue);
    if (delta.delta == null || delta.deltaPercent == null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isGain = delta.delta! >= 0;
    final colour = statusTextColour(
      context,
      isGain ? context.mediaColors.book : colors.error,
    );
    final currencyFmt = NumberFormat.simpleCurrency();
    final percentLabel =
        '${delta.deltaPercent! >= 0 ? '+' : ''}${delta.deltaPercent!.toStringAsFixed(1)}%';
    final absoluteLabel =
        '${delta.delta! >= 0 ? '+' : '−'}${currencyFmt.format(delta.delta!.abs())}';

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(
            isGain ? Icons.trending_up : Icons.trending_down,
            size: 16,
            color: colour,
          ),
          const SizedBox(width: 6),
          Text(
            '$absoluteLabel ($percentLabel) vs price paid',
            key: const Key('value-delta-badge'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colour,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
