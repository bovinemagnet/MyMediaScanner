/// Escaping for the app's CSV exports.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

/// Quotes [value] for a CSV cell where needed, and stops spreadsheet
/// applications from running it as a formula.
String escapeCsv(String value) {
  var escaped = value;
  // Prefix formula-leading cells with a single quote so spreadsheet
  // applications treat them as text rather than executing them.
  if (escaped.startsWith('=') ||
      escaped.startsWith('+') ||
      escaped.startsWith('-') ||
      escaped.startsWith('@') ||
      escaped.startsWith('\t') ||
      escaped.startsWith('\r')) {
    escaped = "'$escaped";
  }
  // Some spreadsheets also split unquoted cells at semicolons and tabs.
  if (escaped.contains(RegExp(r'[,;"\t\r\n]'))) {
    return '"${escaped.replaceAll('"', '""')}"';
  }
  return escaped;
}
