import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'design_components.dart';
import 'sheet_reader.dart';
import 'strings.dart';
import 'theme.dart';
import 'users_page.dart' show mapError;

/// شاشة البيانات (للمدير فقط): حالة القاعدة، رفع Requested / Picked / الفروع، وتصدير نسخة CSV.
class DataPage extends StatefulWidget {
  const DataPage({super.key});
  @override
  State<DataPage> createState() => _DataPageState();
}

class _Upload {
  final String kind; // requested | picked | branches | items
  final String fileName;
  final List<Map<String, dynamic>> rows;
  final List<String> info;
  _Upload(this.kind, this.fileName, this.rows, this.info);
}

class _DataPageState extends State<DataPage> {
  late Future<Map<String, dynamic>> _status = Api.i.dbStatus();
  bool _busy = false;
  String _busyMsg = '';
  int? _days = 7;

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _reloadStatus() => setState(() => _status = Api.i.dbStatus());

  // ---------- قراءة وتحليل الملفات ----------
  static const _dynCols = {
    'Work ID': 'work_id',
    'Work status': 'status',
    'Line number': 'line_no',
    'Item number': 'item',
    'Location': 'location',
    'Work quantity': 'qty',
    'Order number': 'order_no',
    'Work class ID': 'cls',
  };

  _Upload _parseDynamics(String kind, String name, SheetData sd) {
    final idx = <String, int>{};
    _dynCols.forEach((h, k) {
      final i = sd.col(h);
      if (i >= 0) idx[k] = i;
    });
    final missing = _dynCols.entries
        .where((e) => !idx.containsKey(e.value))
        .map((e) => e.key);
    if (missing.isNotEmpty) {
      throw SheetFormatException(tr('err_cols', {'c': missing.join(', ')}));
    }
    String g(List<String> r, String k) {
      final i = idx[k]!;
      return i < r.length ? r[i].trim() : '';
    }

    final rows = <Map<String, dynamic>>[];
    final seenLines = <String>{};
    var skipped = 0;
    var invalid = 0;
    var duplicates = 0;
    for (final r in sd.rows) {
      final item = g(r, 'item');
      final qty = double.tryParse(g(r, 'qty'));
      final ln = double.tryParse(g(r, 'line_no'));
      if (g(r, 'cls') == 'SO Loading' || item.isEmpty) {
        skipped++;
        continue;
      }
      if (qty == null || ln == null) {
        invalid++;
        continue;
      }
      final workId = g(r, 'work_id');
      final orderNo = g(r, 'order_no');
      final rawStatus = g(r, 'status');
      final status = switch (rawStatus.toLowerCase()) {
        'open' => 'Open',
        'closed' => 'Closed',
        _ => rawStatus,
      };
      if (workId.isEmpty ||
          orderNo.isEmpty ||
          ln <= 0 ||
          ln != ln.truncateToDouble() ||
          qty <= 0 ||
          qty != qty.truncateToDouble() ||
          status.isEmpty ||
          (kind == 'requested' && status != 'Open')) {
        invalid++;
        continue;
      }
      if (!seenLines.add('$workId\u0000${ln.toInt()}')) {
        duplicates++;
        continue;
      }
      rows.add({
        'work_id': workId,
        'order_no': orderNo,
        'line_no': ln.toInt(),
        'item': item,
        'location': g(r, 'location'),
        'qty': qty,
        'status': status,
      });
    }
    if (invalid > 0) {
      throw SheetFormatException(tr('err_invalid_rows', {'n': invalid}));
    }
    if (duplicates > 0) {
      throw SheetFormatException(tr('err_duplicate_rows', {'n': duplicates}));
    }
    if (rows.isEmpty) throw SheetFormatException(tr('err_no_rows'));
    final byStatus = <String, int>{};
    for (final r in rows) {
      byStatus[r['status'] as String] = (byStatus[r['status']] ?? 0) + 1;
    }
    final orders = rows.map((r) => r['order_no']).toSet();
    final units = rows.fold<double>(0, (a, r) => a + (r['qty'] as double));
    final info = <String>[
      tr('pv_file', {'f': name}),
      tr('pv_rows', {'n': rows.length}),
      tr('pv_orders', {'n': orders.length}),
      tr('pv_units', {'n': _fmt(units)}),
      tr('pv_status', {
        's': byStatus.entries.map((e) => '${e.key}: ${e.value}').join(' | '),
      }),
      if (kind == 'picked') tr('pv_closed', {'n': byStatus['Closed'] ?? 0}),
      if (skipped > 0) tr('pv_skipped', {'n': skipped}),
    ];
    return _Upload(kind, name, rows, info);
  }

  _Upload _parseBranches(String name, SheetData sd) {
    final st = sd.col('ST');
    final store = sd.col('Store');
    final missing = [if (st < 0) 'ST', if (store < 0) 'Store'];
    if (missing.isNotEmpty) {
      throw SheetFormatException(tr('err_cols', {'c': missing.join(', ')}));
    }
    final map = <String, String>{};
    for (final r in sd.rows) {
      final o = st < r.length ? r[st].trim().toUpperCase() : '';
      final s = store < r.length ? r[store].trim() : '';
      if (o.isNotEmpty && s.isNotEmpty) map[o] = s;
    }
    if (map.isEmpty) throw SheetFormatException(tr('err_no_rows'));
    final rows = [
      for (final e in map.entries) {'order_no': e.key, 'store_name': e.value},
    ];
    final sample = map.entries
        .take(3)
        .map((e) => '${e.key} = ${e.value}')
        .join(' | ');
    return _Upload('branches', name, rows, [
      tr('pv_file', {'f': name}),
      tr('pv_rows', {'n': rows.length}),
      tr('pv_sample', {'s': sample}),
    ]);
  }

  _Upload _parseItems(String name, SheetData sd) {
    final item = sd.col('Item number');
    final barcode = sd.col('Bar code');
    final description = sd.col('Description');
    final imageUrl = sd.col('Image Url');
    final missing = [
      if (item < 0) 'Item number',
      if (barcode < 0) 'Bar code',
      if (description < 0) 'Description',
    ];
    if (missing.isNotEmpty) {
      throw SheetFormatException(tr('err_cols', {'c': missing.join(', ')}));
    }

    String cell(List<String> row, int index) =>
        index >= 0 && index < row.length ? row[index].trim() : '';

    final itemData = <String, Map<String, dynamic>>{};
    final barcodeOwner = <String, String>{};
    final barcodeConflicts = <String, Set<String>>{};
    var missingImages = 0;
    var invalidImages = 0;

    for (final row in sd.rows) {
      final itemCode = cell(row, item);
      if (itemCode.isEmpty) continue;
      final rawBarcode = cell(row, barcode);
      var image = cell(row, imageUrl);
      if (image == '0') image = '';
      final desc = cell(row, description);

      if (image.isNotEmpty) {
        final uri = Uri.tryParse(image);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
          invalidImages++;
          image = '';
        }
      } else {
        missingImages++;
      }

      final data = itemData.putIfAbsent(
        itemCode,
        () => {
          'description': desc,
          'image_url': image,
          'barcodes': <String, String>{},
        },
      );
      if (desc.isNotEmpty && (data['description'] as String).isEmpty) {
        data['description'] = desc;
      }
      if (image.isNotEmpty && (data['image_url'] as String).isEmpty) {
        data['image_url'] = image;
      }
      if (image.isNotEmpty &&
          (data['image_url'] as String).isNotEmpty &&
          data['image_url'] != image) {
        throw SheetFormatException(
          tr('err_item_image_conflict', {'item': itemCode}),
        );
      }

      final normalized = rawBarcode.trim().replaceFirst(RegExp(r'^0+'), '');
      if (normalized.isEmpty) continue;
      final previous = barcodeOwner[normalized];
      if (previous != null && previous != itemCode) {
        barcodeConflicts
            .putIfAbsent(normalized, () => {previous})
            .add(itemCode);
      } else {
        barcodeOwner[normalized] = itemCode;
      }
      (data['barcodes'] as Map<String, String>)[normalized] = rawBarcode;
    }

    if (barcodeConflicts.isNotEmpty) {
      final details = barcodeConflicts.entries
          .map((entry) => '${entry.key}: ${entry.value.join(', ')}')
          .join('; ');
      throw SheetFormatException(
        tr('err_barcode_conflict', {
          'n': barcodeConflicts.length,
          'd': details,
        }),
      );
    }
    if (itemData.isEmpty) throw SheetFormatException(tr('err_no_rows'));

    final rows = <Map<String, dynamic>>[];
    for (final entry in itemData.entries) {
      final data = entry.value;
      final barcodes = data['barcodes'] as Map<String, String>;
      if (barcodes.isEmpty) {
        rows.add({
          'item': entry.key,
          'barcode': '',
          'raw': '',
          'description': data['description'],
          'image_url': data['image_url'],
        });
      } else {
        for (final bc in barcodes.entries) {
          rows.add({
            'item': entry.key,
            'barcode': bc.key,
            'raw': bc.value,
            'description': data['description'],
            'image_url': data['image_url'],
          });
        }
      }
    }
    return _Upload('items', name, rows, [
      tr('pv_file', {'f': name}),
      tr('pv_item_count', {'n': itemData.length}),
      tr('pv_barcode_count', {'n': barcodeOwner.length}),
      tr('pv_rows', {'n': rows.length}),
      if (missingImages > 0) tr('pv_missing_images', {'n': missingImages}),
      if (invalidImages > 0) tr('pv_invalid_images', {'n': invalidImages}),
    ]);
  }

  String _fmt(double v) =>
      v == v.truncateToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  Future<void> _pickAndUpload(String kind) async {
    if (_busy) return;
    final isCsv = kind == 'branches';
    final isItems = kind == 'items';
    PlatformFile? f;
    try {
      f = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: isItems
            ? ['xlsx', 'xlsm', 'csv', 'txt']
            : (isCsv ? ['csv', 'txt'] : ['xlsx', 'xlsm']),
      );
    } catch (_) {
      _toast(tr('err_file_read'));
      return;
    }
    if (f == null) return;

    _Upload up;
    try {
      final bytes = await f.readAsBytes();
      final sd = readSheet(f.name, bytes);
      up = isItems
          ? _parseItems(f.name, sd)
          : (isCsv
                ? _parseBranches(f.name, sd)
                : _parseDynamics(kind, f.name, sd));
    } on SheetFormatException catch (e) {
      _toast(switch (e.message) {
        'type' => tr('err_file_type'),
        'empty' => tr('err_file_empty'),
        'zip' || 'nosheet' => tr('err_file_read'),
        final m => m,
      });
      return;
    } catch (_) {
      _toast(tr('err_file_read'));
      return;
    }
    if (!mounted) return;

    List<Map<String, dynamic>> barcodeConflicts = [];
    if (isItems) {
      try {
        barcodeConflicts = await Api.i.barcodeConflicts(up.rows);
      } catch (e) {
        if (mounted) _toast(mapError(e));
        return;
      }
    }
    if (!mounted) return;

    var allowBarcodeChanges = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: Lang.i.dir,
          child: AlertDialog(
            title: Text(tr('preview')),
            content: SizedBox(
              width: 440,
              height: 380,
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final line in up.info)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(line),
                            ),
                          if (barcodeConflicts.isNotEmpty) ...[
                            const Divider(),
                            Text(
                              tr('barcode_db_conflicts', {
                                'n': barcodeConflicts.length,
                              }),
                              style: const TextStyle(
                                color: badRed,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            for (final conflict in barcodeConflicts)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  tr('barcode_conflict_row', {
                                    'barcode': conflict['barcode'],
                                    'old': conflict['existing_item'],
                                    'new': conflict['incoming_item'],
                                  }),
                                  textDirection: TextDirection.ltr,
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (barcodeConflicts.isNotEmpty)
                    CheckboxListTile(
                      value: allowBarcodeChanges,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(tr('approve_barcode_changes')),
                      onChanged: (value) => setDialogState(
                        () => allowBarcodeChanges = value ?? false,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: barcodeConflicts.isNotEmpty && !allowBarcodeChanges
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(tr('confirm_upload')),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;

    setState(() {
      _busy = true;
      _busyMsg = tr('uploading');
    });
    var uploaded = 0;
    try {
      if (kind == 'items') {
        const chunk = 300;
        for (var i = 0; i < up.rows.length; i += chunk) {
          final part = up.rows.sublist(i, (i + chunk).clamp(0, up.rows.length));
          uploaded += await Api.i.importItems(
            part,
            approvedConflicts: allowBarcodeChanges
                ? barcodeConflicts
                : const [],
          );
        }
      } else if (kind == 'branches') {
        const chunk = 400;
        for (var i = 0; i < up.rows.length; i += chunk) {
          final part = up.rows.sublist(i, (i + chunk).clamp(0, up.rows.length));
          uploaded += await Api.i.importBranches(part);
        }
      } else {
        uploaded += await Api.i.importExport(kind, up.rows);
      }
      if (mounted) _toast(tr('up_done', {'n': uploaded}));
      _reloadStatus();
    } catch (e) {
      if (mounted) {
        _toast(
          uploaded == 0
              ? mapError(e)
              : tr('up_partial', {'n': uploaded, 'e': mapError(e)}),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- التصدير ----------
  String _local(Object? v) {
    if (v == null) return '';
    final d = DateTime.tryParse('$v');
    if (d == null) return '$v';
    final l = d.toLocal();
    String two(int x) => x.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
  }

  Future<void> _export(String fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyMsg = tr('uploading');
    });
    try {
      final data = await Api.i.exportAll(fn, _days);
      if (data.isEmpty) {
        if (mounted) _toast(tr('exp_empty'));
        return;
      }
      final isLines = fn == 'app_export_lines';
      final keys = isLines
          ? [
              'order_no',
              'store_name',
              'work_id',
              'line_no',
              'item',
              'description',
              'location',
              'requested_qty',
              'picked_qty',
              'packed_qty',
              'damage_qty',
              'nf_qty',
              'packed_by',
              'packed_at',
              'created_at',
            ]
          : [
              'at',
              'order_no',
              'store_name',
              'pallet_no',
              'line_no',
              'item',
              'kind',
              'qty',
              'by_name',
              'detail',
            ];
      const timeKeys = {'packed_at', 'created_at', 'at'};
      final bytes = buildCsv(
        keys,
        data.map(
          (r) => [
            for (final k in keys) timeKeys.contains(k) ? _local(r[k]) : r[k],
          ],
        ),
      );
      final now = DateTime.now();
      String two(int x) => x.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
      final saved = await FilePicker.saveFile(
        fileName: '${isLines ? 'qc_lines' : 'qc_log'}_$stamp.csv',
        bytes: bytes,
        mimeType: 'text/csv',
      );
      if (!mounted) return;
      // على الويب بيرجّع null أحيانًا بعد التنزيل، فنعتبر العملية تمّت.
      _toast(
        saved == null && !_isWeb
            ? tr('exp_cancel')
            : tr('exp_done', {'n': data.length}),
      );
    } catch (e) {
      if (mounted) _toast(mapError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const bool _isWeb = kIsWeb;

  // ---------- الواجهة ----------
  Widget _card(String title, List<Widget> children) => GlassCard(
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );

  Widget _statusCard() => FutureBuilder<Map<String, dynamic>>(
    future: _status,
    builder: (c, s) {
      if (s.connectionState != ConnectionState.done) {
        return _card(tr('db_status'), [const LinearProgressIndicator()]);
      }
      if (s.hasError) {
        return _card(tr('db_status'), [
          Text(mapError(s.error!), style: const TextStyle(color: badRed)),
        ]);
      }
      final d = s.data!;
      final used = (d['db_bytes'] as num) / 1048576;
      final limit = (d['limit_bytes'] as num) / 1048576;
      final ratio = (used / limit).clamp(0.0, 1.0);
      final warn = ratio >= 0.8;
      final la = d['last_archive'] as Map?;
      final oldest = d['oldest_order'] == null
          ? '-'
          : _local(d['oldest_order']).split(' ').first;
      return _card(tr('db_status'), [
        Text(
          tr('db_size', {
            'used': used.toStringAsFixed(1),
            'limit': limit.toStringAsFixed(0),
          }),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: ratio,
          minHeight: 8,
          color: warn ? badRed : okGreen,
          backgroundColor: cream,
        ),
        if (warn)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tr('db_warn'),
              style: const TextStyle(
                color: badRed,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          tr('db_counts', {
            'o': d['orders'],
            'l': d['lines'],
            'b': d['branches'],
          }),
        ),
        Text(tr('db_oldest', {'d': oldest})),
        const SizedBox(height: 4),
        Text(
          la == null
              ? tr('db_archive_none')
              : tr('db_archive_last', {
                  'd': _local(la['at']),
                  'ok': la['ok'] ?? 0,
                  'bad': la['failed'] ?? 0,
                  'skip': la['skipped'] ?? 0,
                }),
          style: TextStyle(
            color: la != null && (la['failed'] ?? 0) != 0 ? badRed : grayText,
          ),
        ),
      ]);
    },
  );

  Widget _uploadBtn(String kind, String label, String hint) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _pickAndUpload(kind),
            icon: const AppIcon(AppIcons.upload),
            label: Text(label),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
          child: Text(
            hint,
            style: const TextStyle(fontSize: 12, color: grayText),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AppNavigationFrame(
      selected: AppDestination.data,
      child: ListenableBuilder(
        listenable: Lang.i,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(tr('data_title')),
            actions: [
              const LangButton(),
              IconButton(
                tooltip: tr('refresh'),
                onPressed: _reloadStatus,
                icon: const AppIcon(AppIcons.refresh),
              ),
            ],
          ),
          body: Stack(
            children: [
              ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  _statusCard(),
                  _card(tr('upload'), [
                    _uploadBtn('items', tr('up_items'), tr('up_hint_items')),
                    _uploadBtn(
                      'requested',
                      tr('up_requested'),
                      tr('up_hint_xlsx'),
                    ),
                    _uploadBtn('picked', tr('up_picked'), tr('up_hint_xlsx')),
                    _uploadBtn(
                      'branches',
                      tr('up_branches'),
                      tr('up_hint_csv'),
                    ),
                  ]),
                  _card(tr('export'), [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        tr('exp_backup_note'),
                        style: const TextStyle(fontSize: 12, color: grayText),
                      ),
                    ),
                    DropdownButtonFormField<int?>(
                      initialValue: _days,
                      decoration: InputDecoration(
                        labelText: tr('exp_period'),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(value: 7, child: Text(tr('exp_7'))),
                        DropdownMenuItem(value: 30, child: Text(tr('exp_30'))),
                        DropdownMenuItem(
                          value: null,
                          child: Text(tr('exp_all')),
                        ),
                      ],
                      onChanged: (v) => setState(() => _days = v),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _export('app_export_lines'),
                        icon: const AppIcon(AppIcons.download),
                        label: Text(tr('exp_lines')),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _export('app_export_log'),
                        icon: const AppIcon(AppIcons.history),
                        label: Text(tr('exp_log')),
                      ),
                    ),
                  ]),
                ],
              ),
              if (_busy)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black26,
                    child: Center(
                      child: GlassCard(
                        margin: EdgeInsets.zero,
                        padding: const EdgeInsets.all(20),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(width: 16),
                            Text(_busyMsg),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
