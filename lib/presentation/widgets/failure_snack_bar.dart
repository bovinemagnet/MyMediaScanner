/// The message shown when something the user asked for failed.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:material_ui/material_ui.dart';

/// A message that stands out as a failure, in the error colours of [colours].
///
/// The text needs its own colour, as the theme's is for the background of an
/// ordinary message. Takes the colours rather than a context, which may be
/// gone by the time something fails.
SnackBar failureSnackBar(ColorScheme colours, String message) => SnackBar(
      content: Text(
        message,
        style: TextStyle(color: colours.onErrorContainer),
      ),
      backgroundColor: colours.errorContainer,
    );
