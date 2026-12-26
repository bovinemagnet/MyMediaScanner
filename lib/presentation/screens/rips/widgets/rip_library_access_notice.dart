// Tells the user when the rip library folder can't be read, and offers
// the two ways out: check again, or choose the folder again.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';

/// Lets the user choose the rip library folder in the native picker and
/// stores it. Returns the path, or null when they cancel.
///
/// `setPickedPath` also captures a security-scoped bookmark while the
/// picker's sandbox grant is live, so the folder stays readable after a
/// restart.
Future<String?> pickRipLibraryFolder(WidgetRef ref) async {
  final notifier = ref.read(ripLibraryPathProvider.notifier);
  final path = await FilePicker.platform.getDirectoryPath();
  if (path != null) await notifier.setPickedPath(path);
  return path;
}

/// Checks again whether the rip library folder can be read, and says so
/// when it can't: with the notice already on screen, it would look as if
/// nothing had happened.
///
/// Returns whether to go on, so false also when [context] has gone.
Future<bool> retryRipLibraryAccess(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final available = await ref.read(ripLibraryAccessProvider.notifier).retry();
  if (!available) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Still can’t open the rip library folder')),
      );
  }
  return available && context.mounted;
}

/// Shown while the rip library folder can't be read; takes no space
/// otherwise.
class RipLibraryAccessNotice extends ConsumerStatefulWidget {
  const RipLibraryAccessNotice({
    super.key,
    this.margin = EdgeInsets.zero,
    this.showPath = true,
  });

  /// Space around the notice, present only while it is shown.
  final EdgeInsets margin;

  /// Whether to name the folder; not needed next to its path field.
  final bool showPath;

  @override
  ConsumerState<RipLibraryAccessNotice> createState() =>
      _RipLibraryAccessNoticeState();
}

class _RipLibraryAccessNoticeState
    extends ConsumerState<RipLibraryAccessNotice> {
  bool _checking = false;

  Future<void> _retry() async {
    setState(() => _checking = true);
    try {
      await retryRipLibraryAccess(context, ref);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the last answer while checking again, so the notice doesn't
    // blink.
    final access = ref.watch(ripLibraryAccessProvider).value;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: access == null || access == RipLibraryAccess.available
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: widget.margin,
              child: _buildNotice(
                context,
                denied: access == RipLibraryAccess.denied,
              ),
            ),
    );
  }

  Widget _buildNotice(BuildContext context, {required bool denied}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final path = ref.watch(ripLibraryPathProvider).value ?? '';

    final message = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.folder_off_outlined,
          size: 20,
          applyTextScaling: true,
          color: colors.error,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                denied
                    ? 'No permission to open the rip library folder'
                    : 'Can’t find the rip library folder',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 2),
              Text(
                denied
                    ? 'Choose the folder again to give the app access. '
                        'You can still browse your albums.'
                    : 'If it’s on an external drive, connect it. Otherwise, '
                        'choose the folder again. You can still browse your '
                        'albums.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              if (widget.showPath) ...[
                const SizedBox(height: 4),
                Text(
                  path,
                  style: theme.textTheme.bodySmall?.copyWith(
                    // onSurfaceVariant is too faint on the tint in Vault light.
                    color: colors.onSurface.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    // Constant, where the default shrinks to nothing at large text sizes.
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        TextButton(
          onPressed: _checking ? null : _retry,
          // Not the primary colour: as text it is too faint on this
          // background in the Popcorn and Kinetic light themes.
          style: TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            padding: padding,
          ),
          child: const Text('Try again'),
        ),
        FilledButton(
          onPressed: () => pickRipLibraryFolder(ref),
          style: FilledButton.styleFrom(
            // Neutral, as the accents clash with the tint in some themes.
            foregroundColor: colors.onSurface,
            backgroundColor: colors.onSurface.withValues(alpha: 0.12),
            padding: padding,
          ),
          child: const Text('Choose folder…'),
        ),
      ],
    );

    // Larger text needs more room before the buttons fit beside it.
    final sideBySide = 640 * MediaQuery.textScalerOf(context).scale(14) / 14;

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          // A tint of the error colour sets it apart from the album cards
          // and fields around it, which share the surface tones.
          color: Color.alphaBlend(
            colors.error.withValues(alpha: 0.1),
            colors.surface,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= sideBySide
              ? Row(
                  children: [
                    Expanded(child: message),
                    const SizedBox(width: 16),
                    actions,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    message,
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: actions),
                  ],
                ),
        ),
      ),
    );
  }
}
