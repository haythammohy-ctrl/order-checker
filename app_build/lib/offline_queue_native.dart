import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'offline_queue_failure.dart';

class OfflineQueue {
  OfflineQueue({this.factory, this.databasePath});

  DatabaseFactory? factory;
  final String? databasePath;
  Database? _db;
  Future<void> _dbMutex = Future<void>.value();
  bool _syncing = false;

  Future<Database> _database() async {
    if (_db != null) return _db!;
    if (factory == null) {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        sqfliteFfiInit();
        factory = databaseFactoryFfi;
      } else {
        factory = databaseFactory;
      }
    }

    final dbFactory = factory!;
    final path = databasePath ?? await _defaultDatabasePath(dbFactory);
    _db = await dbFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE offline_operations (
              tx_id TEXT PRIMARY KEY,
              payload TEXT NOT NULL,
              status TEXT NOT NULL
                CHECK (status IN ('pending', 'sending', 'failed')),
              error_reason TEXT,
              created_at TEXT NOT NULL
            )
          ''');
          await db.execute(
            'CREATE INDEX offline_operations_status_created '
            'ON offline_operations(status, created_at)',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('''
              CREATE TABLE offline_operations_v2 (
                tx_id TEXT PRIMARY KEY,
                payload TEXT NOT NULL,
                status TEXT NOT NULL
                  CHECK (status IN ('pending', 'sending', 'failed')),
                error_reason TEXT,
                created_at TEXT NOT NULL
              )
            ''');
            await db.execute('''
              INSERT INTO offline_operations_v2
                (tx_id, payload, status, error_reason, created_at)
              SELECT tx_id, payload, status, NULL, created_at
                FROM offline_operations
            ''');
            await db.execute('DROP TABLE offline_operations');
            await db.execute(
              'ALTER TABLE offline_operations_v2 '
              'RENAME TO offline_operations',
            );
            await db.execute(
              'CREATE INDEX offline_operations_status_created '
              'ON offline_operations(status, created_at)',
            );
          }
        },
      ),
    );
    await _recoverInterruptedOperations();
    await _migrateLegacyQueue();
    return _db!;
  }

  Future<String> _defaultDatabasePath(DatabaseFactory dbFactory) async {
    String? basePath;
    if (Platform.isWindows) {
      basePath =
          Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['APPDATA'];
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null) {
        basePath =
            '$home${Platform.pathSeparator}Library'
            '${Platform.pathSeparator}Application Support';
      }
    } else if (Platform.isLinux) {
      basePath = Platform.environment['XDG_DATA_HOME'];
      if (basePath == null) {
        final home = Platform.environment['HOME'];
        if (home != null) {
          basePath =
              '$home${Platform.pathSeparator}.local'
              '${Platform.pathSeparator}share';
        }
      }
    }

    if (basePath == null) {
      return '${await dbFactory.getDatabasesPath()}'
          '${Platform.pathSeparator}order_checker_offline.db';
    }
    final directory = Directory(
      '$basePath${Platform.pathSeparator}OrderChecker',
    );
    await directory.create(recursive: true);
    return '${directory.path}${Platform.pathSeparator}order_checker_offline.db';
  }

  Future<void> initialize() async {
    await _withDbLock(() async {
      await _database();
    });
  }

  Future<T> _withDbLock<T>(Future<T> Function() action) {
    final completer = Completer<void>();
    final previous = _dbMutex;
    _dbMutex = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }

  Future<void> _recoverInterruptedOperations() async {
    final db = _db!;
    await db.update('offline_operations', {
      'status': 'pending',
    }, where: "status = 'sending'");
  }

  Future<void> _migrateLegacyQueue() async {
    final preferences = await SharedPreferences.getInstance();
    final legacy = preferences.getStringList('offline_queue');
    if (legacy == null || legacy.isEmpty) return;

    await _db!.transaction((txn) async {
      for (var index = 0; index < legacy.length; index++) {
        final decoded = jsonDecode(legacy[index]);
        if (decoded is! Map) {
          throw const FormatException('Invalid legacy offline operation');
        }
        final params = Map<String, dynamic>.from(decoded);
        final txId = _ensureTransactionId(params, legacy[index], index);
        params['p_tx_id'] = txId;
        await txn.insert('offline_operations', {
          'tx_id': txId,
          'payload': jsonEncode(params),
          'status': 'pending',
          'error_reason': null,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });

    await preferences.remove('offline_queue');
  }

  String _ensureTransactionId(
    Map<String, dynamic> params,
    String serialized,
    int index,
  ) {
    final existing = params['p_tx_id'];
    if (existing is String && existing.trim().isNotEmpty) return existing;
    return 'legacy_${base64Url.encode(utf8.encode('$index:$serialized'))}';
  }

  Future<void> enqueue(Map<String, dynamic> params) async {
    final payload = Map<String, dynamic>.from(params);
    final txId = payload['p_tx_id'];
    if (txId is! String || txId.trim().isEmpty) {
      throw ArgumentError.value(txId, 'p_tx_id', 'Must be a non-empty string');
    }

    await _withDbLock(() async {
      final db = await _database();
      await db.insert('offline_operations', {
        'tx_id': txId,
        'payload': jsonEncode(payload),
        'status': 'pending',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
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
        final operation = await _withDbLock(() async {
          final db = await _database();
          return db.transaction((txn) async {
            final rows = await txn.query(
              'offline_operations',
              columns: ['tx_id', 'payload'],
              where: "status = 'pending'",
              orderBy: 'created_at, tx_id',
            );
            final eligible = rows.where(
              (row) => !deferred.contains(row['tx_id']),
            );
            if (eligible.isEmpty) return null;
            final row = eligible.first;
            await txn.update(
              'offline_operations',
              {'status': 'sending'},
              where: 'tx_id = ? AND status = ?',
              whereArgs: [row['tx_id'], 'pending'],
            );
            return Map<String, Object?>.from(row);
          });
        });

        if (operation == null) break;
        final txId = operation['tx_id']! as String;
        try {
          final payload = Map<String, dynamic>.from(
            jsonDecode(operation['payload']! as String) as Map,
          );
          await send(payload);
          await _withDbLock(() async {
            final db = await _database();
            await db.delete(
              'offline_operations',
              where: 'tx_id = ? AND status = ?',
              whereArgs: [txId, 'sending'],
            );
          });
          synced++;
        } on OfflineQueuePermanentFailure catch (error) {
          await _withDbLock(() async {
            final db = await _database();
            await db.update(
              'offline_operations',
              {'status': 'failed', 'error_reason': error.reason},
              where: 'tx_id = ? AND status = ?',
              whereArgs: [txId, 'sending'],
            );
          });
        } catch (_) {
          await _withDbLock(() async {
            final db = await _database();
            await db.update(
              'offline_operations',
              {'status': 'pending'},
              where: 'tx_id = ? AND status = ?',
              whereArgs: [txId, 'sending'],
            );
          });
          deferred.add(txId);
        }
      }
      return synced;
    } finally {
      _syncing = false;
    }
  }

  Future<int> count() async {
    return _withDbLock(() async {
      final db = await _database();
      final result = await db.rawQuery(
        "SELECT COUNT(*) AS count FROM offline_operations "
        "WHERE status IN ('pending', 'sending')",
      );
      return Sqflite.firstIntValue(result) ?? 0;
    });
  }

  Future<List<OfflineQueueFailure>> failures() async {
    return _withDbLock(() async {
      final db = await _database();
      final rows = await db.query(
        'offline_operations',
        columns: ['tx_id', 'error_reason'],
        where: "status = 'failed'",
        orderBy: 'created_at, tx_id',
      );
      return rows
          .map(
            (row) => OfflineQueueFailure(
              txId: row['tx_id']! as String,
              reason: row['error_reason'] as String? ?? 'unknown',
            ),
          )
          .toList();
    });
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    await db?.close();
  }
}
