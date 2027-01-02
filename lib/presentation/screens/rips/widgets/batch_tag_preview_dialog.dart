/// Dialog previewing batch tag changes before they are applied.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/presentation/providers/batch_metadata_edit_provider.dart';
import 'package:mymediascanner/presentation/widgets/failure_snack_bar.dart';

String _count(int count, String noun) => '$count $noun${count == 1 ? '' : 's'}';

/// Says which of the files in [edit] are left alone, or null if none are.
String? _skippedNote(BatchMetadataEditState edit, {required bool applied}) {
  final skipped = edit.pendingChanges.length - edit.affectedTrackCount;
  if (skipped == 0) return null;
  final one = skipped == 1;
  final left = switch ((applied, one)) {
    (true, true) => 'was left as it was',
    (true, false) => 'were left as they were',
    (false, true) => 'will be left as it is',
    (false, false) => 'will be left as they are',
  };
  return '${_count(skipped, 'MP3 file')} $left: '
      'tags are only written to FLAC files.';
}

/// Closes the dialog that [context] belongs to, writes the prepared tag
/// changes, and says how that went, with a way to undo them.
///
/// The dialog is gone before the files are written, so nothing after that
/// may use its context or ref.
Future<void> closeAndApplyBatchTags(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  final colours = Theme.of(context).colorScheme;
  final notifier = container.read(batchMetadataEditProvider.notifier);
  Navigator.of(context).pop();

  void showFailure() {
    final state = container.read(batchMetadataEditProvider);
    if (state.status != BatchEditStatus.error) return;
    messenger.showSnackBar(
      failureSnackBar(colours, state.error ?? 'An error occurred.'),
    );
  }

  await notifier.applyChanges();
  showFailure();
  final state = container.read(batchMetadataEditProvider);
  if (state.status != BatchEditStatus.applied) return;

  // The message goes as soon as another edit is applied, as undoing this one
  // after that could undo part of the other. Only a message on screen can be
  // closed, so one still waiting its turn is closed when it appears.
  late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> message;
  var visible = false;
  var superseded = false;
  void closeIfSuperseded() {
    if (visible && superseded) message.close();
  }

  final nextEdit = container.listen(batchMetadataEditProvider, (_, next) {
    if (next.status != BatchEditStatus.applying) return;
    superseded = true;
    closeIfSuperseded();
  });
  message = messenger.showSnackBar(
    SnackBar(
      content: Text(
        [
          if (state.affectedTrackCount == 0)
            'Album artist changed in the library only.'
          else
            'Tags updated on ${_count(state.affectedTrackCount, 'track')} '
                'across ${_count(state.affectedAlbumCount, 'album')}.',
          ?_skippedNote(state, applied: true),
        ].join(' '),
      ),
      duration: const Duration(seconds: 30),
      // By default a message with an action stays until it is used, and every
      // later message waits behind it.
      persist: false,
      onVisible: () {
        visible = true;
        closeIfSuperseded();
      },
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          nextEdit.close();
          await notifier.undoChanges(state);
          showFailure();
        },
      ),
    ),
  );
  await message.closed;
  nextEdit.close();
}

/// Shows a summary of which tags will change (old → new) across the selected
/// tracks and albums.  Offers "Back" and "Confirm & Apply" buttons.
class BatchTagPreviewDialog extends ConsumerWidget {
  const BatchTagPreviewDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(batchMetadataEditProvider);
    final theme = Theme.of(context);
    final tracks = _count(state.affectedTrackCount, 'track');
    final skippedNote = _skippedNote(state, applied: false);

    // Collect unique tag keys being changed.
    final changedTagKeys = <String>{};
    for (final changes in state.pendingChanges.values) {
      changedTagKeys.addAll(changes.keys);
    }

    // Collect old → new samples per tag key.
    final tagSamples = <String, ({String? oldValue, String newValue})>{};
    for (final key in changedTagKeys) {
      // Find the first track that has both original and pending.
      String? oldVal;
      String? newVal;
      for (final trackId in state.pendingChanges.keys) {
        if (state.pendingChanges[trackId]?.containsKey(key) == true) {
          newVal = state.pendingChanges[trackId]![key];
          oldVal = state.originalValues[trackId]?[key];
          break;
        }
      }
      if (newVal != null) {
        tagSamples[key] = (oldValue: oldVal, newValue: newVal);
      }
    }

    return AlertDialog(
      title: Text(
        state.affectedTrackCount == 0
            ? 'Preview'
            : 'Preview — ${_count(state.affectedAlbumCount, 'Album')} '
                '($tracks)',
      ),
      content: SizedBox(
        width: 480,
        child: state.pendingChanges.isEmpty
            ? const Text('No changes to apply.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.affectedTrackCount == 0
                        ? 'The album artist will be changed in the library '
                            'only:'
                        : 'The following tags will be written to $tracks:',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  ...tagSamples.entries.map((entry) {
                    final key = entry.key;
                    final sample = entry.value;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _TagChangeRow(
                        tagKey: key,
                        oldValue: sample.oldValue,
                        newValue: sample.newValue,
                      ),
                    );
                  }),
                  if (skippedNote != null) ...[
                    Text(skippedNote, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 8),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'An undo option will be available for 30 seconds after applying.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Back'),
        ),
        FilledButton(
          onPressed: state.pendingChanges.isEmpty
              ? null
              : () => closeAndApplyBatchTags(context),
          child: const Text('Confirm & Apply'),
        ),
      ],
    );
  }
}

/// Displays a single tag change row: KEY: old → new.
class _TagChangeRow extends StatelessWidget {
  const _TagChangeRow({
    required this.tagKey,
    required this.oldValue,
    required this.newValue,
  });

  final String tagKey;
  final String? oldValue;
  final String newValue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            tagKey,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (oldValue != null && oldValue!.isNotEmpty) ...[
                Text(
                  oldValue!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                const SizedBox(height: 2),
              ],
              Text(
                newValue,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: accentTextColour(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
