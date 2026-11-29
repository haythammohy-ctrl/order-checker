import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// قراءة ملفات xlsx و csv كجدول نصوص (الصف الأول عناوين). بتتحول لقائمة Map بالعناوين.
class SheetData {
  final List<String> headers;
  final List<List<String>> rows;
  SheetData(this.headers, this.rows);

  int col(String name) => headers.indexWhere(
    (h) => h.trim().toLowerCase() == name.trim().toLowerCase(),
  );
}

class SheetFormatException implements Exception {
  final String message;
  SheetFormatException(this.message);
  @override
  String toString() => message;
}

SheetData readSheet(String fileName, Uint8List bytes) {
  final n = fileName.toLowerCase();
  final List<List<String>> all;
  if (n.endsWith('.xlsx') || n.endsWith('.xlsm')) {
    all = _readXlsx(bytes);
  } else if (n.endsWith('.csv') || n.endsWith('.txt')) {
    all = _readCsv(bytes);
  } else {
    throw SheetFormatException('type');
  }
  if (all.isEmpty) throw SheetFormatException('empty');
  final headers = all.first.map((h) => h.trim()).toList();
  final rows = all
      .skip(1)
      .where((r) => r.any((c) => c.trim().isNotEmpty))
      .toList();
  return SheetData(headers, rows);
}

// ---------- CSV ----------
const _win1256High = <int>[
  0x20AC,
  0x067E,
  0x201A,
  0x0192,
  0x201E,
  0x2026,
  0x2020,
  0x2021,
  0x02C6,
  0x2030,
  0x0679,
  0x2039,
  0x0152,
  0x0686,
  0x0698,
  0x0688,
  0x06AF,
  0x2018,
  0x2019,
  0x201C,
  0x201D,
  0x2022,
  0x2013,
  0x2014,
  0x06A9,
  0x2122,
  0x0691,
  0x203A,
  0x0153,
  0x200C,
  0x200D,
  0x06BA,
  0x00A0,
  0x060C,
  0x00A2,
  0x00A3,
  0x00A4,
  0x00A5,
  0x00A6,
  0x00A7,
  0x00A8,
  0x00A9,
  0x06BE,
  0x00AB,
  0x00AC,
  0x00AD,
  0x00AE,
  0x00AF,
  0x00B0,
  0x00B1,
  0x00B2,
  0x00B3,
  0x00B4,
  0x00B5,
  0x00B6,
  0x00B7,
  0x00B8,
  0x00B9,
  0x061B,
  0x00BB,
  0x00BC,
  0x00BD,
  0x00BE,
  0x061F,
  0x06C1,
  0x0621,
  0x0622,
  0x0623,
  0x0624,
  0x0625,
  0x0626,
  0x0627,
  0x0628,
  0x0629,
  0x062A,
  0x062B,
  0x062C,
  0x062D,
  0x062E,
  0x062F,
  0x0630,
  0x0631,
  0x0632,
  0x0633,
  0x0634,
  0x0635,
  0x0636,
  0x00D7,
  0x0637,
  0x0638,
  0x0639,
  0x063A,
  0x0640,
  0x0641,
  0x0642,
  0x0643,
  0x00E0,
  0x0644,
  0x00E2,
  0x0645,
  0x0646,
  0x0647,
  0x0648,
  0x00E7,
  0x00E8,
  0x00E9,
  0x00EA,
  0x00EB,
  0x0649,
  0x064A,
  0x00EE,
  0x00EF,
  0x064B,
  0x064C,
  0x064D,
  0x064E,
  0x00F4,
  0x064F,
  0x0650,
  0x00F7,
  0x0651,
  0x00F9,
  0x0652,
  0x00FB,
  0x00FC,
  0x200E,
  0x200F,
  0x06D2,
];

String _decodeCsvBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  try {
    return utf8.decode(bytes, allowMalformed: false);
  } on FormatException {
    final sb = StringBuffer();
    for (final b in bytes) {
      if (b < 0x80) {
        sb.writeCharCode(b);
      } else {
        sb.writeCharCode(_win1256High[b - 0x80]);
      }
    }
    return sb.toString();
  }
}

List<List<String>> _readCsv(Uint8List bytes) {
  var text = _decodeCsvBytes(bytes);
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  final delim =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : (('\t'.allMatches(firstLine).length > ','.allMatches(firstLine).length)
            ? '\t'
            : ',');
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQ = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQ) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQ = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      inQ = true;
    } else if (ch == delim) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

// ---------- XLSX ----------
int _colIndex(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c >= 65 && c <= 90) {
      n = n * 26 + (c - 64);
    } else if (c >= 97 && c <= 122) {
      n = n * 26 + (c - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

String _num(String v) {
  final t = v.trim();
  if (t.contains('E') || t.contains('e')) {
    final d = double.tryParse(t);
    if (d != null) {
      return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
    }
  }
  if (RegExp(r'^-?\d+\.0+$').hasMatch(t)) {
    return t.replaceFirst(RegExp(r'\.0+$'), '');
  }
  return v;
}

List<List<String>> _readXlsx(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw SheetFormatException('zip');
  }
  ArchiveFile? find(String name) {
    for (final f in zip) {
      if (f.name == name) return f;
    }
    return null;
  }

  String read(ArchiveFile f) =>
      utf8.decode(f.content as List<int>, allowMalformed: true);

  final shared = <String>[];
  final ss = find('xl/sharedStrings.xml');
  if (ss != null) {
    final doc = XmlDocument.parse(read(ss));
    for (final si in doc.findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  ArchiveFile? sheet;
  final wb = find('xl/workbook.xml');
  final rels = find('xl/_rels/workbook.xml.rels');
  if (wb != null && rels != null) {
    final wbDoc = XmlDocument.parse(read(wb));
    final firstSheet = wbDoc.findAllElements('sheet').firstOrNull;
    final rid =
        firstSheet?.getAttribute('r:id') ?? firstSheet?.getAttribute('id');
    if (rid != null && rid.isNotEmpty) {
      final relDoc = XmlDocument.parse(read(rels));
      for (final rel in relDoc.findAllElements('Relationship')) {
        if (rel.getAttribute('Id') == rid) {
          var target = (rel.getAttribute('Target') ?? '').replaceAll('\\', '/');
          while (target.startsWith('/')) {
            target = target.substring(1);
          }
          if (target.isNotEmpty && !target.startsWith('xl/')) {
            target = 'xl/$target';
          }
          sheet = find(target);
          break;
        }
      }
    }
  }
  sheet ??= find('xl/worksheets/sheet1.xml');
  if (sheet == null) {
    int sheetOrder(String name) {
      final m = RegExp(r'sheet(\d+)\.xml$').firstMatch(name);
      return m == null ? 999999 : int.parse(m.group(1)!);
    }

    final names =
        zip
            .where(
              (f) =>
                  f.name.startsWith('xl/worksheets/sheet') &&
                  f.name.endsWith('.xml'),
            )
            .toList()
          ..sort((a, b) => sheetOrder(a.name).compareTo(sheetOrder(b.name)));
    if (names.isEmpty) throw SheetFormatException('nosheet');
    sheet = names.first;
  }

  final doc = XmlDocument.parse(read(sheet));
  final rows = <List<String>>[];
  for (final r in doc.findAllElements('row')) {
    final cells = <int, String>{};
    var maxC = -1;
    var auto = 0;
    for (final c in r.findElements('c')) {
      final ref = c.getAttribute('r');
      final idx = ref != null ? _colIndex(ref) : auto;
      auto = idx + 1;
      final t = c.getAttribute('t');
      String val = '';
      if (t == 'inlineStr') {
        val = c.findAllElements('t').map((e) => e.innerText).join();
      } else {
        final v = c.getElement('v')?.innerText ?? '';
        if (t == 's') {
          final i = int.tryParse(v);
          val = (i != null && i < shared.length) ? shared[i] : '';
        } else if (t == 'str' || t == 'b' || t == 'e') {
          val = v;
        } else {
          val = _num(v);
        }
      }
      cells[idx] = val;
      if (idx > maxC) maxC = idx;
    }
    rows.add([for (var i = 0; i <= maxC; i++) cells[i] ?? '']);
  }
  return rows;
}

// ---------- CSV للتصدير (UTF-8 مع BOM عشان Excel يقرأ العربي صح) ----------
Uint8List buildCsv(List<String> headers, Iterable<List<Object?>> rows) {
  String esc(Object? v) {
    var s = v == null ? '' : '$v';
    if (v is! num && s.isNotEmpty) {
      final trimmed = s.trimLeft();
      if (trimmed.startsWith('=') ||
          trimmed.startsWith('+') ||
          trimmed.startsWith('-') ||
          trimmed.startsWith('@') ||
          s.startsWith('\t') ||
          s.startsWith('\r')) {
        s = "'$s";
      }
    }
    if (s.contains(',') ||
        s.contains('"') ||
        s.contains('\n') ||
        s.contains('\r')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  final sb = StringBuffer('﻿');
  sb.write('${headers.map(esc).join(',')}\r\n');
  for (final r in rows) {
    sb.write('${r.map(esc).join(',')}\r\n');
  }
  return Uint8List.fromList(utf8.encode(sb.toString()));
}
