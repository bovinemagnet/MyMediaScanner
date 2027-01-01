import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_media_colors.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';

/// Displays an OCR confidence score with visual feedback.
///
/// - High confidence (>= 0.80): green tonal container with tick icon
/// - Medium confidence (0.50-0.79): amber tonal container with info icon
/// - Low confidence (< 0.50): red tonal container with warning icon
class OcrConfidenceIndicator extends StatelessWidget {
  const OcrConfidenceIndicator({
    super.key,
    required this.confidence,
    this.searchTermUsed,
  });

  final double confidence;
  final String? searchTermUsed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final (icon, colour, label) = _getIndicatorStyle(context, colors);
    final textColour = statusTextColour(context, colour);
    final detailColour = statusTextColour(context, colors.onSurfaceVariant);
    final percentage = (confidence * 100).round();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: textColour, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Text recognised from cover ($percentage% confidence)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: textColour,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (searchTermUsed != null && searchTermUsed!.isNotEmpty)
                  Text(
                    'Searched: "$searchTermUsed"',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: detailColour,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: detailColour,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  (IconData, Color, String) _getIndicatorStyle(
    BuildContext context,
    ColorScheme colors,
  ) {
    if (confidence >= 0.80) {
      return (
        Icons.check_circle_outline,
        context.mediaColors.book,
        'High confidence — results should be accurate',
      );
    } else if (confidence >= 0.50) {
      return (
        Icons.info_outline,
        Colors.amber,
        'Medium confidence — please verify the details',
      );
    } else {
      return (
        Icons.warning_amber_outlined,
        colors.error,
        'Low confidence — consider entering details manually',
      );
    }
  }
}
