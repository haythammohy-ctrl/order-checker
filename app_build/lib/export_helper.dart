import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

String _csvCell(Object? value) {
  var text = value?.toString() ?? '';
  if (value is! num && text.isNotEmpty) {
    final trimmed = text.trimLeft();
    if (trimmed.startsWith('=') ||
        trimmed.startsWith('+') ||
        trimmed.startsWith('-') ||
        trimmed.startsWith('@') ||
        text.startsWith('\t') ||
        text.startsWith('\r')) {
      text = "'$text";
    }
  }
  if (text.contains(',') ||
      text.contains('"') ||
      text.contains('\n') ||
      text.contains('\r')) {
    text = '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

Uint8List buildExcelCsv(List<String> headers, Iterable<List<Object?>> rows) {
  final buffer = StringBuffer('\ufeff');
  buffer.writeln(headers.map(_csvCell).join(','));
  for (final row in rows) {
    buffer.writeln(row.map(_csvCell).join(','));
  }
  return Uint8List.fromList(utf8.encode(buffer.toString()));
}

Future<Uri?> saveXlsx({
  required String fileName,
  required List<String> headers,
  required Iterable<List<Object?>> rows,
}) {
  final csvName = fileName.toLowerCase().endsWith('.xlsx')
      ? '${fileName.substring(0, fileName.length - 5)}.csv'
      : (fileName.toLowerCase().endsWith('.csv') ? fileName : '$fileName.csv');
  return FilePicker.saveFile(
    fileName: csvName,
    bytes: buildExcelCsv(headers, rows),
    mimeType: 'text/csv',
  );
}
