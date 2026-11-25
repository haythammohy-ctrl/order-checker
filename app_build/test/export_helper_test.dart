import 'package:flutter_test/flutter_test.dart';

import 'dart:convert';

import 'package:order_checker/export_helper.dart';
import 'package:order_checker/sheet_reader.dart';

void main() {
  test('CSV export includes header, BOM and escaped commas', () {
    final bytes = buildExcelCsv(
      ['Item', 'Description'],
      [
        ['123', 'Widget, large'],
        ['456', 'A "quoted" item'],
      ],
    );
    final text = utf8.decode(bytes);

    expect(bytes.take(3).toList(), [0xef, 0xbb, 0xbf]);
    expect(text, contains('Item,Description'));
    expect(text, contains('"Widget, large"'));
    expect(text, contains('"A ""quoted"" item"'));
  });

  test('CSV export neutralizes formula injection prefixes', () {
    final bytes1 = buildExcelCsv(
      ['A', 'B', 'C', 'D', 'E'],
      [
        ['=1+1', '+cmd', '-2+3', '@SUM(A1)', -5],
      ],
    );
    final text1 = utf8.decode(bytes1);
    expect(text1, contains("'=1+1,'+cmd,'-2+3,'@SUM(A1),-5"));

    final bytes2 = buildCsv(
      ['A', 'B', 'C', 'D', 'E'],
      [
        ['=1+1', '+cmd', '-2+3', '@SUM(A1)', -5],
      ],
    );
    final text2 = utf8.decode(bytes2);
    expect(text2, contains("'=1+1,'+cmd,'-2+3,'@SUM(A1),-5"));
  });
}
