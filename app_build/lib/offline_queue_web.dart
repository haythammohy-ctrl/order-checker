import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'offline_queue_failure.dart';

class OfflineQueue {
  Future<void> _mutex = Future<void>.value();
  bool _syncing = false;

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = Completer<void>();
    final previous = _mutex;
    _mutex = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }

  Future<List<Map<String, dynamic>>> _read() async {
    final preferences = await SharedPreferences.getInstance();
    final serialized = preferences.getStringList('offline_queue_v2');
    if (serialized == null) {
      final legacy = preferences.getStringList('offline_queue') ?? [];
      final migrated = <Map<String, dynamic>>[];
      for (var index = 0; index < legacy.length; index++) {
        final decoded = Map<String, dynamic>.from(
          jsonDecode(legacy[index]) as Map,
        );
        final txId =
            decoded['p_tx_id'] as String? ??
            'legacy_${base64Url.encode(utf8.encode('$index:${legacy[index]}'))}';
        decoded['p_tx_id'] = txId;
        migrated.add({
          'tx_id': txId,
          'payload': jsonEncode(decoded),
          'status': 'pending',
          'error_reason': null,
        });
      }
      await preferences.setStringList(
        'offline_queue_v2',
        migrated.map(jsonEncode).toList(),
      );
      await preferences.remove('offline_queue');
      return migrated;
    }
    if (preferences.containsKey('offline_queue')) {
      await preferences.remove('offline_queue');
    }

    final rows = serialized
        .map((value) => Map<String, dynamic>.from(jsonDecode(value) as Map))
        .toList();
    var changed = false;
    for (final row in rows) {
      if (row['status'] == 'sending') {
        row['status'] = 'pending';
        changed = true;
      }
    }
    if (changed) {
      await preferences.setStringList(
        'offline_queue_v2',
        rows.map(jsonEncode).toList(),
      );
    }
    return rows;
  }

  Future<void> _write(List<Map<String, dynamic>> rows) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      'offline_queue_v2',
      rows.map(jsonEncode).toList(),
    );
  }

  Future<void> initialize() async {
    await _locked(_read);
  }

  Future<void> enqueue(Map<String, dynamic> params) async {
    final txId = params['p_tx_id'];
    if (txId is! String || txId.trim().isEmpty) {
      throw ArgumentError.value(txId, 'p_tx_id', 'Must be a non-empty string');
    }
    await _locked(() async {
      final rows = await _read();
      if (rows.any((row) => row['tx_id'] == txId)) return;
      rows.add({
        'tx_id': txId,
        'payload': jsonEncode(params),
        'status': 'pending',
        'error_reason': null,
      });
      await _write(rows);
    });
  }

  Future<int> sync(
    Future<Object?> Function(Map<String, dynamic> params) send,
  ) async {
    if (_syncing) return 0;
    _syncing = true;
    var synced = 0;
    final deferred = <String>{};
    try {
      while (true) {
        final row = await _locked(() async {
          final rows = await _read();
          final index = rows.indexWhere(
            (item) =>
                item['status'] == 'pending' &&
                !deferred.contains(item['tx_id']),
          );
          if (index < 0) return null;
          final operation = rows[index];
          operation['status'] = 'sending';
          rows[index] = operation;
          await _write(rows);
          return Map<String, dynamic>.from(operation);
        });
        if (row == null) break;
        try {
          await send(
            Map<String, dynamic>.from(
              jsonDecode(row['payload'] as String) as Map,
            ),
          );
          await _locked(() async {
            final rows = await _read();
            rows.removeWhere((item) => item['tx_id'] == row['tx_id']);
            await _write(rows);
          });
          synced++;
        } on OfflineQueuePermanentFailure catch (error) {
          await _locked(() async {
            final rows = await _read();
            for (final item in rows) {
              if (item['tx_id'] == row['tx_id']) {
                item['status'] = 'failed';
                item['error_reason'] = error.reason;
              }
            }
            await _write(rows);
          });
        } catch (_) {
          await _locked(() async {
            final rows = await _read();
            for (final item in rows) {
              if (item['tx_id'] == row['tx_id']) item['status'] = 'pending';
            }
            await _write(rows);
          });
          deferred.add(row['tx_id'] as String);
        }
      }
      return synced;
    } finally {
      _syncing = false;
    }
  }

  Future<int> count() => _locked(() async {
    final rows = await _read();
    return rows
        .where(
          (row) => row['status'] == 'pending' || row['status'] == 'sending',
        )
        .length;
  });

  Future<List<OfflineQueueFailure>> failures() => _locked(() async {
    final rows = await _read();
    return rows
        .where((row) => row['status'] == 'failed')
        .map(
          (row) => OfflineQueueFailure(
            txId: row['tx_id'] as String,
            reason: row['error_reason'] as String? ?? 'unknown',
          ),
        )
        .toList();
  });
}
