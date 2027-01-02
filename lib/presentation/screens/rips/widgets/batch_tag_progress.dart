/// Progress of writing the tags of several albums.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/presentation/providers/batch_metadata_edit_provider.dart';

/// Shows how far the batch tag editor is with writing files, and nothing when
/// it isn't writing any. The dialog itself is gone by then.
class BatchTagProgress extends ConsumerWidget {
  const BatchTagProgress({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(batchMetadataEditProvider.select((state) =>
        state.status == BatchEditStatus.applying ? state.progress : null));
    if (progress == null || progress.total == 0) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final (:done, :total) = progress;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.edit_outlined,
                  size: 18, color: accentTextColour(context)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Writing tags — $done/$total track${total == 1 ? '' : 's'}',
                  style: theme.textTheme.labelMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: done / total),
        ],
      ),
    );
  }
}
