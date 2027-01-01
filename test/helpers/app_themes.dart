/// Every theme the app offers, by name.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';

final appThemes = <String, ThemeData>{
  'Classic light': AppTheme.light(),
  'Classic dark': AppTheme.dark(),
  'Popcorn light': AppTheme.popcornLight(),
  'Popcorn dark': AppTheme.popcornDark(),
  'Kinetic light': AppTheme.kineticLight(),
  'Kinetic dark': AppTheme.kineticDark(),
  'Vault light': AppTheme.vaultLight(),
  'Vault dark': AppTheme.vaultDark(),
  'Index light': AppTheme.indexLight(),
  'Index dark': AppTheme.indexDark(),
};
