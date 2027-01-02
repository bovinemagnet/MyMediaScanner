// Author: Paul Snow

import 'package:material_ui/material_ui.dart';

/// One star of a rating: gold if [filled], otherwise only its outline.
///
/// Gold is too faint on a light background, and darkened it turns brown, so in
/// light themes a filled star has a dark outline as well.
class RatingStar extends StatelessWidget {
  const RatingStar({
    super.key,
    this.filled = true,
    this.size = 14,
    this.semanticLabel,
  });

  final bool filled;
  final double size;
  final String? semanticLabel;

  static const _lightOutline = Color(0xFF8A5600);

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    return Semantics(
      label: semanticLabel,
      child: Stack(
        children: [
          if (filled) Icon(Icons.star, size: size, color: Colors.amber.shade700),
          if (isLight || !filled)
            Icon(
              Icons.star_border,
              size: size,
              color: isLight ? _lightOutline : Colors.amber.shade700,
            ),
        ],
      ),
    );
  }
}
