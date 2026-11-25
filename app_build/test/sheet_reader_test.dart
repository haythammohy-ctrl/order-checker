import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_checker/sheet_reader.dart';

void main() {
  test('decodes Windows-1256 Arabic CSV', () {
    // "ST,Store\r\nST1,فرع المعادي" in Windows-1256:
    // ف=0xDD ر=0xD1 ع=0xDA space=0x20 ا=0xC7 ل=0xE1 م=0xE3 ع=0xDA ا=0xC7 د=0xCF ي=0xED
    final bytes = Uint8List.fromList([
      ...utf8.encode('ST,Store\r\nST1,'),
      0xDD,
      0xD1,
      0xDA,
      0x20,
      0xC7,
      0xE1,
      0xE3,
      0xDA,
      0xC7,
      0xCF,
      0xED,
    ]);
    final sd = readSheet('branches.csv', bytes);
    expect(sd.headers, ['ST', 'Store']);
    expect(sd.rows.single, ['ST1', 'فرع المعادي']);
  });

  test(
    'reads first sheet ordered by workbook.xml and strips .0 from numbers',
    () {
      final archive = Archive();
      void addXml(String path, String xml) {
        final data = utf8.encode(xml);
        archive.addFile(ArchiveFile(path, data.length, data));
      }

      addXml(
        'xl/workbook.xml',
        '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            '<sheets>'
            '<sheet name="First" sheetId="1" r:id="rId2"/>'
            '<sheet name="Second" sheetId="2" r:id="rId1"/>'
            '</sheets>'
            '</workbook>',
      );
      addXml(
        'xl/_rels/workbook.xml.rels',
        '<Relationships>'
            '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
            '<Relationship Id="rId2" Target="worksheets/sheet2.xml"/>'
            '</Relationships>',
      );
      addXml(
        'xl/worksheets/sheet1.xml',
        '<worksheet><sheetData><row><c t="inlineStr"><is><t>Wrong</t></is></c></row></sheetData></worksheet>',
      );
      addXml(
        'xl/worksheets/sheet2.xml',
        '<worksheet><sheetData>'
            '<row><c r="A1" t="inlineStr"><is><t>Item</t></is></c><c r="B1" t="inlineStr"><is><t>Qty</t></is></c></row>'
            '<row><c r="A2"><v>12345.0</v></c><c r="B2"><v>10.00</v></c></row>'
            '</sheetData></worksheet>',
      );

      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final sd = readSheet('test.xlsx', bytes);
      expect(sd.headers, ['Item', 'Qty']);
      expect(sd.rows.single, ['12345', '10']);
    },
  );
}
