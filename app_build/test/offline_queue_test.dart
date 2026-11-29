import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:order_checker/offline_queue_native.dart';
import 'package:order_checker/offline_queue_failure.dart';

void main() {
  late String databasePath;
  late OfflineQueue queue;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    databasePath =
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'offline_queue_${DateTime.now().microsecondsSinceEpoch}.db';
    queue = OfflineQueue(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    await queue.initialize();
  });

  tearDown(() async {
    await queue.close();
    await databaseFactoryFfi.deleteDatabase(databasePath);
  });

  Map<String, dynamic> operation(String txId) => {
    'p_tx_id': txId,
    'p_work_id': 'work-1',
    'p_item': 'sku-1',
    'p_qty': 1,
  };

  test('concurrent enqueue during sync is not lost', () async {
    await queue.enqueue(operation('tx-1'));
    final requestStarted = Completer<void>();
    final finishRequest = Completer<void>();
    final sent = <String>[];

    final syncing = queue.sync((params) async {
      sent.add(params['p_tx_id'] as String);
      if (sent.length == 1) {
        requestStarted.complete();
        await finishRequest.future;
      }
      return {'status': 'ok'};
    });

    await requestStarted.future;
    await Future.wait([
      queue.enqueue(operation('tx-2')),
      queue.enqueue(operation('tx-3')),
    ]);
    finishRequest.complete();

    expect(await syncing, 3);
    expect(sent.toSet(), {'tx-1', 'tx-2', 'tx-3'});
    expect(await queue.count(), 0);
  });

  test('duplicate txId is enqueued only once', () async {
    await Future.wait([
      queue.enqueue(operation('same-tx')),
      queue.enqueue(operation('same-tx')),
    ]);

    expect(await queue.count(), 1);
  });

  test('failed operation remains pending and can be retried', () async {
    await queue.enqueue(operation('retry-tx'));

    expect(
      await queue.sync((_) async => throw TimeoutException('network timeout')),
      0,
    );
    expect(await queue.count(), 1);

    expect(await queue.sync((_) async => {'status': 'ok'}), 1);
    expect(await queue.count(), 0);
  });

  test(
    'one failed operation does not block later pending operations',
    () async {
      await queue.enqueue(operation('a-fails'));
      await queue.enqueue(operation('b-succeeds'));
      final attempted = <String>[];

      expect(
        await queue.sync((params) async {
          final txId = params['p_tx_id'] as String;
          attempted.add(txId);
          if (txId == 'a-fails') throw TimeoutException('network timeout');
          return {'status': 'ok'};
        }),
        1,
      );
      expect(attempted, ['a-fails', 'b-succeeds']);
      expect(await queue.count(), 1);
    },
  );

  test('permanent rejection is retained as failed and never retried', () async {
    await queue.enqueue(operation('locked-tx'));
    var attempts = 0;

    expect(
      await queue.sync((_) async {
        attempts++;
        throw const OfflineQueuePermanentFailure('locked');
      }),
      0,
    );
    expect(await queue.count(), 0);
    final failures = await queue.failures();
    expect(failures.length, 1);
    expect(failures.single.txId, 'locked-tx');
    expect(failures.single.reason, 'locked');

    expect(
      await queue.sync((_) async {
        attempts++;
        return {'status': 'ok'};
      }),
      0,
    );
    expect(attempts, 1);
  });

  test('upgrades existing v1 queue rows without losing them', () async {
    await queue.close();
    final oldDb = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE offline_operations (
              tx_id TEXT PRIMARY KEY,
              payload TEXT NOT NULL,
              status TEXT NOT NULL CHECK (status IN ('pending', 'sending')),
              created_at TEXT NOT NULL
            )
          ''');
          await db.execute(
            'CREATE INDEX offline_operations_status_created '
            'ON offline_operations(status, created_at)',
          );
        },
      ),
    );
    await oldDb.insert('offline_operations', {
      'tx_id': 'v1-tx',
      'payload': jsonEncode(operation('v1-tx')),
      'status': 'pending',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await oldDb.close();

    queue = OfflineQueue(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    await queue.initialize();

    expect(await queue.count(), 1);
    expect(await queue.sync((_) async => {'status': 'ok'}), 1);
  });

  test('legacy SharedPreferences rows migrate once and are cleared', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('offline_queue', [
      jsonEncode(operation('legacy-tx')),
    ]);

    await queue.close();
    queue = OfflineQueue(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    await queue.initialize();

    expect(await queue.count(), 1);
    expect(prefs.getStringList('offline_queue'), isNull);
    expect(
      await queue.sync((params) async {
        expect(params['p_tx_id'], 'legacy-tx');
        return {'status': 'ok'};
      }),
      1,
    );
    expect(await queue.count(), 0);
  });

  test('interrupted sending row is recovered as pending on startup', () async {
    await queue.close();
    final db = await databaseFactoryFfi.openDatabase(databasePath);
    await db.insert('offline_operations', {
      'tx_id': 'interrupted-tx',
      'payload': jsonEncode(operation('interrupted-tx')),
      'status': 'sending',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await db.close();

    queue = OfflineQueue(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    await queue.initialize();

    expect(await queue.count(), 1);
    expect(
      await queue.sync((params) async {
        expect(params['p_tx_id'], 'interrupted-tx');
        return {'status': 'ok'};
      }),
      1,
    );
    expect(await queue.count(), 0);
  });
}
