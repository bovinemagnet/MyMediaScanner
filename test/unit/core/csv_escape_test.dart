import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/csv_escape.dart';

void main() {
  test('leaves plain text alone', () {
    expect(escapeCsv('Amélie'), 'Amélie');
  });

  // Spreadsheets may split an unquoted cell at any of these, and then run
  // what follows as a formula.
  for (final separator in [',', ';', '\t', '\r', '\n']) {
    test('quotes a cell containing ${separator.codeUnits}', () {
      expect(escapeCsv('a$separator=1+1'), '"a$separator=1+1"');
    });
  }
}
