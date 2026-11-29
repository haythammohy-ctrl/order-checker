import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'network_error_classifier.dart';
import 'offline_queue.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// ملخص طلب في القائمة الرئيسية.
class OrderSummary {
  final String workId;
  final String orderNo;
  final String? storeName;
  final int total;
  final int reviewed;
  final int shortage;
  final int damage;
  final int missing;
  final String? lockedByName;
  final bool lockedByMe;
  final String createdAt;
  final String? approvedAt;
  final String? approvedByName;

  OrderSummary({
    required this.workId,
    required this.orderNo,
    required this.storeName,
    required this.total,
    required this.reviewed,
    required this.shortage,
    this.damage = 0,
    this.missing = 0,
    required this.lockedByName,
    required this.lockedByMe,
    required this.createdAt,
    required this.approvedAt,
    required this.approvedByName,
  });

  factory OrderSummary.fromJson(Map<String, dynamic> j) => OrderSummary(
    workId: j['work_id'] as String,
    orderNo: (j['order_no'] ?? '') as String,
    storeName: j['store_name'] as String?,
    total: (j['total_lines'] as num).toInt(),
    reviewed: (j['reviewed_lines'] as num).toInt(),
    shortage: (j['shortage_lines'] as num).toInt(),
    damage: ((j['damage_lines'] as num?) ?? 0).toInt(),
    missing: ((j['missing_lines'] as num?) ?? 0).toInt(),
    lockedByName: j['locked_by_name'] as String?,
    lockedByMe: j['locked_by_me'] == true,
    createdAt: j['created_at'] as String,
    approvedAt: j['approved_at'] as String?,
    approvedByName: j['approved_by_name'] as String?,
  );

  int get pending => total - reviewed;
  double get progress => total == 0 ? 0 : reviewed / total;
  bool get complete => total > 0 && reviewed >= total;

  /// مقفول بواسطة مراجع آخر
  bool get lockedByOther => lockedByName != null && !lockedByMe;
}

class OrderCursor {
  const OrderCursor({required this.createdAt, required this.workId});

  final String createdAt;
  final String workId;

  factory OrderCursor.after(OrderSummary order) =>
      OrderCursor(createdAt: order.createdAt, workId: order.workId);
}

class OrderPage {
  const OrderPage({required this.orders, required this.nextCursor});

  final List<OrderSummary> orders;
  final OrderCursor? nextCursor;
  bool get hasMore => nextCursor != null;
}

/// سطر (صنف) في الأوردر. الكمية المتوقعة مش بتتبعت للتطبيق: العدّ أعمى.
class Line {
  final int lineNo;
  final String item;
  final String description;
  final String imageUrl;
  final List<String> barcodes; // متوحّدة: من غير مسافات وأصفار في الأول
  num counted;
  num damage;
  num notFound;
  bool reviewed;
  final bool hasPick;
  final String pickStatus;

  Line({
    required this.lineNo,
    required this.item,
    required this.description,
    required this.imageUrl,
    required this.barcodes,
    required this.counted,
    required this.damage,
    required this.notFound,
    required this.reviewed,
    required this.hasPick,
    String? pickStatus,
  }) : pickStatus = pickStatus ?? (hasPick ? 'Closed' : 'Open');

  factory Line.fromJson(Map<String, dynamic> j) => Line(
    lineNo: (j['line_no'] as num).toInt(),
    item: (j['item'] ?? '') as String,
    description: (j['description'] ?? '') as String,
    imageUrl: (j['image_url'] ?? '') as String,
    barcodes: ((j['barcodes'] ?? const []) as List)
        .map((e) => e.toString())
        .toList(),
    counted: (j['counted'] ?? 0) as num,
    damage: (j['damage'] ?? 0) as num,
    notFound: (j['not_found'] ?? 0) as num,
    reviewed: j['reviewed'] == true,
    hasPick:
        (j['pick_status'] as String?)?.toLowerCase() == 'closed' ||
        j['has_pick'] == true,
    pickStatus:
        (j['pick_status'] as String?) ??
        (j['has_pick'] == true ? 'Closed' : 'Open'),
  );

  bool get hasShortage => damage + notFound > 0;

  /// Combine source rows into one blind-count card per SKU.
  static List<Line> groupByItem(Iterable<Line> source) {
    final ordered = source.toList()
      ..sort((a, b) => a.lineNo.compareTo(b.lineNo));
    final groups = <String, List<Line>>{};
    for (final line in ordered) {
      groups.putIfAbsent(line.item, () => []).add(line);
    }

    return [
      for (final group in groups.values)
        Line(
          lineNo: group.first.lineNo,
          item: group.first.item,
          description: group
              .firstWhere(
                (line) => line.description.isNotEmpty,
                orElse: () => group.first,
              )
              .description,
          imageUrl: group
              .firstWhere(
                (line) => line.imageUrl.isNotEmpty,
                orElse: () => group.first,
              )
              .imageUrl,
          barcodes: group.expand((line) => line.barcodes).toSet().toList(),
          counted: group.fold<num>(0, (sum, line) => sum + line.counted),
          damage: group.fold<num>(0, (sum, line) => sum + line.damage),
          notFound: group.fold<num>(0, (sum, line) => sum + line.notFound),
          reviewed: group.every((line) => line.reviewed),
          hasPick: group.any((line) => line.hasPick),
          pickStatus: group.any((line) => line.hasPick) ? 'Closed' : 'Open',
        ),
    ];
  }

  /// توحيد الباركود: نشيل المسافات والأصفار اللي في الأول (EAN/UPC/GTIN).
  static String normBarcode(String s) =>
      s.trim().replaceFirst(RegExp(r'^0+'), '');

  /// هل الكود المقروء (باركود أو SKU) يخص السطر ده؟
  bool matchesCode(String code) {
    final c = code.trim();
    if (c.isEmpty) return false;
    return item == c || barcodes.contains(normBarcode(c));
  }
}

/// نتيجة تأكيد كمية من السيرفر.
class ConfirmResult {
  final String status;
  // ok | over | recount_required | shortage | locked | no_pallet | no_line | invalid
  final num? clearedNf;

  ConfirmResult(this.status, {this.clearedNf});

  factory ConfirmResult.fromJson(Map<String, dynamic> j) => ConfirmResult(
    (j['status'] ?? 'invalid') as String,
    clearedNf: j['cleared_nf'] as num?,
  );
}

class Api {
  Api._();
  static final Api i = Api._();

  final OfflineQueue _offlineQueue = OfflineQueue();

  SupabaseClient get _db => Supabase.instance.client;
  String? token;
  String? name;
  String role = 'checker';
  bool get isAdmin => role == 'admin';

  Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  Future<void> initializeOfflineQueue() => _offlineQueue.initialize();

  Future<String> _deviceId() async {
    final prefs = await _p;
    final existing = prefs.getString('device_id');
    if (existing != null &&
        RegExp(r'^[0-9a-fA-F]{32,128}$').hasMatch(existing)) {
      return existing;
    }
    final random = Random.secure();
    final id = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await prefs.setString('device_id', id);
    return id;
  }

  Future<bool> login(String p) async {
    final r = await _db.rpc(
      'app_login',
      params: {'p_pin': p, 'p_device_id': await _deviceId()},
    ) as List;
    if (r.isEmpty) return false;
    token = r.first['token'] as String?;
    name = r.first['name'] as String?;
    role = (r.first['role'] as String?) ?? 'checker';
    return token != null && token!.isNotEmpty;
  }

  /// امسح بيانات الدخول القديمة؛ لا نحفظ بيانات جلسة على الجهاز ولا ندعم دخولًا Offline.
  Future<bool> tryAutoLogin() async {
    final prefs = await _p;
    await prefs.remove('pin');
    await prefs.remove('token');
    await prefs.remove('name');
    await prefs.remove('role');
    return false;
  }

  Future<void> logout() async {
    final t = token;
    token = null;
    name = null;
    role = 'checker';
    if (t != null && t.isNotEmpty) {
      try {
        await _db.rpc('app_logout', params: {'p_token': t});
      } catch (_) {}
    }
    final prefs = await _p;
    await prefs.remove('pin');
    await prefs.remove('token');
    await prefs.remove('name');
    await prefs.remove('role');
  }

  // ---- الطلبات ----
  Future<OrderPage> orders({
    String status = 'open',
    String search = '',
    OrderCursor? cursor,
    int limit = 100,
  }) async {
    final response = await _db.rpc(
      'app_list_orders',
      params: {
        'p_token': token,
        'p_status': status,
        'p_search': search,
        'p_limit': limit + 1,
        'p_cursor_created_at': cursor?.createdAt,
        'p_cursor_work_id': cursor?.workId,
      },
    ) as List;
    final allRows = response
        .map((e) => OrderSummary.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final hasMore = allRows.length > limit;
    final rows = allRows.take(limit).toList();
    return OrderPage(
      orders: rows,
      nextCursor: hasMore ? OrderCursor.after(rows.last) : null,
    );
  }

  /// بيقفل الطلب لصالح المراجع ويرجّع/ينشئ البالتة المفتوحة.
  /// status: ok | locked | no_order
  Future<Map<String, dynamic>> openOrder(String work) async {
    final r = await _db.rpc(
      'app_open_order',
      params: {'p_token': token, 'p_work_id': work},
    );
    return Map<String, dynamic>.from(r as Map);
  }

  Future<bool> heartbeat(String work) async {
    final r = await _db.rpc(
      'app_heartbeat',
      params: {'p_token': token, 'p_work_id': work},
    );
    return r == true;
  }

  Future<void> releaseOrder(String work) async {
    await _db.rpc(
      'app_release_order',
      params: {'p_token': token, 'p_work_id': work},
    );
  }

  Future<void> forceUnlock(String work) async {
    await _db.rpc(
      'app_force_unlock',
      params: {'p_token': token, 'p_work_id': work},
    );
  }

  Future<Map<String, dynamic>> approveOrder(String work) async {
    final r = await _db.rpc(
      'app_approve_order',
      params: {'p_token': token, 'p_work_id': work},
    );
    return Map<String, dynamic>.from(r as Map);
  }

  /// status: ok | empty | locked | no_order
  Future<Map<String, dynamic>> newPallet(String work) async {
    final r = await _db.rpc(
      'app_new_pallet',
      params: {'p_token': token, 'p_work_id': work},
    );
    return Map<String, dynamic>.from(r as Map);
  }

  Future<Map<String, dynamic>> reopenLastPallet(String work) async {
    final r = await _db.rpc(
      'app_reopen_last_pallet',
      params: {'p_token': token, 'p_work_id': work},
    );
    return Map<String, dynamic>.from(r as Map);
  }

  Future<List<Line>> lines(String work) async {
    final r = await _db.rpc(
      'app_get_order_lines',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    final ls = r.map((e) => Line.fromJson(Map<String, dynamic>.from(e as Map)));
    return Line.groupByItem(ls);
  }

  /// تأكيد إجمالي كمية الصنف عبر كل سطور الـ WMS المطابقة له.
  /// في حالة فشل الاتصال، يتم حفظ العملية في طابور محلي (Offline Queue).
  Future<ConfirmResult> confirm(
    String work,
    String item,
    num qty, {
    num nf = 0,
    num damage = 0,
    String? txId,
    bool recount = false,
  }) async {
    final operationTxId = txId ?? _newOperationTxId();
    final params = {
      'p_token': token,
      'p_work_id': work,
      'p_item': item,
      'p_qty': qty,
      'p_nf': nf,
      'p_damage': damage,
      'p_client_ts': DateTime.now().toUtc().toIso8601String(),
      'p_tx_id': operationTxId,
      'p_recount': recount,
    };

    try {
      final r = await _db.rpc('app_confirm_item_count', params: params);
      return ConfirmResult.fromJson(Map<String, dynamic>.from(r as Map));
    } catch (e) {
      if (isRetryableNetworkError(e)) {
        await _offlineQueue.enqueue(params);
        return ConfirmResult('offline_queued');
      }
      rethrow;
    }
  }

  String _newOperationTxId() {
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'offline_${DateTime.now().microsecondsSinceEpoch}_$suffix';
  }

  bool isRetryableNetworkError(Object error) {
    if (isNetworkFailure(error)) return true;
    if (error is! PostgrestException) return false;
    return error.code == null ||
        const {
          '408',
          '429',
          '502',
          '503',
          '504',
          '08000',
          '08001',
          '08003',
          '08004',
          '08006',
          '08007',
          '08P01',
          '57014',
        }.contains(error.code);
  }

  Future<int> syncOfflineQueue() async {
    return _offlineQueue.sync((params) async {
      Object? result;
      try {
        result = await _db.rpc('app_confirm_item_count', params: params);
      } catch (error) {
        final reason = _permanentRpcFailureReason(error);
        if (reason != null) {
          throw OfflineQueuePermanentFailure(reason);
        }
        rethrow;
      }
      if (result is! Map) {
        throw const OfflineQueuePermanentFailure('invalid_response');
      }
      if (result['status'] != 'ok') {
        final reason = result['status']?.toString().trim();
        throw OfflineQueuePermanentFailure(
          reason == null || reason.isEmpty ? 'invalid_response' : reason,
        );
      }
      return result;
    });
  }

  Future<int> getOfflineQueueCount() => _offlineQueue.count();

  Future<List<OfflineQueueFailure>> getOfflineQueueFailures() =>
      _offlineQueue.failures();

  String? _permanentRpcFailureReason(Object error) {
    if (error is! PostgrestException || isRetryableNetworkError(error)) {
      return null;
    }

    final message = [
      error.message,
      error.details?.toString() ?? '',
      error.hint?.toString() ?? '',
    ].join(' ').toLowerCase();
    const permanentMarkers = [
      'locked',
      'invalid session',
      'invalid token',
      'no_line',
      'no_order',
      'no_pallet',
      'permission denied',
    ];
    for (final marker in permanentMarkers) {
      if (message.contains(marker)) return marker.replaceAll(' ', '_');
    }
    if (const {'28000', 'PGRST301', 'PGRST302'}.contains(error.code)) {
      return 'invalid_session';
    }
    if (error.code == '42501') return 'permission_denied';
    if (error.code != null &&
        (error.code!.startsWith('22') || error.code!.startsWith('23'))) {
      return 'invalid_operation (${error.code})';
    }
    return null;
  }

  Future<Map<String, dynamic>> undoLastCount(
    String work,
    String item, {
    required String txId,
  }) async {
    final r = await _db.rpc(
      'app_undo_last_count',
      params: {
        'p_token': token,
        'p_work_id': work,
        'p_item': item,
        'p_tx_id': txId,
      },
    );
    return Map<String, dynamic>.from(r as Map);
  }

  Future<Map<String, dynamic>> logScanIncident(
    String work, {
    required String incident,
    String? item,
    String? barcode,
    required int quantity,
  }) async {
    final r = await _db.rpc(
      'app_log_scan_incident',
      params: {
        'p_token': token,
        'p_work_id': work,
        'p_incident': incident,
        'p_item': item,
        'p_barcode': barcode,
        'p_qty': quantity,
      },
    );
    return Map<String, dynamic>.from(r as Map);
  }

  Future<List<Map<String, dynamic>>> palletContents(
    String work,
    String pallet,
  ) async {
    final r = await _db.rpc(
      'app_pallet_contents',
      params: {'p_token': token, 'p_work_id': work, 'p_pallet_no': pallet},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> palletSummary(String work) async {
    final r = await _db.rpc(
      'app_pallet_summary',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> palletDetail(String work) async {
    final r = await _db.rpc(
      'app_pallet_detail',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> orderReport(String work) async {
    final r = await _db.rpc(
      'app_order_report',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> shortageSlip(String work) async {
    final r = await _db.rpc(
      'app_shortage_slip',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> reviewerKpi(DateTime day) async {
    final r = await _db.rpc(
      'app_reviewer_kpi',
      params: {
        'p_token': token,
        'p_day':
            '${day.year.toString().padLeft(4, '0')}-'
            '${day.month.toString().padLeft(2, '0')}-'
            '${day.day.toString().padLeft(2, '0')}',
        'p_timezone': 'Africa/Cairo',
      },
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<int> attachDamagePhoto({
    required String work,
    required int lineNo,
    required String pallet,
    required String reason,
    Uint8List? bytes,
  }) async {
    final result = await _db.rpc(
      'app_attach_damage_photo',
      params: {
        'p_token': token,
        'p_work_id': work,
        'p_line_no': lineNo,
        'p_pallet_no': pallet,
        'p_reason': reason,
        'p_photo_base64': bytes == null ? null : base64Encode(bytes),
      },
    );
    return (result as num).toInt();
  }

  Future<List<Map<String, dynamic>>> damagePhotos(String work) async {
    final r = await _db.rpc(
      'app_damage_photos',
      params: {'p_token': token, 'p_work_id': work},
    ) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> damagePhoto(int id) async {
    final r = await _db.rpc(
      'app_damage_photo',
      params: {'p_token': token, 'p_photo_id': id},
    ) as List;
    if (r.isEmpty) throw StateError('damage_photo_missing');
    final row = Map<String, dynamic>.from(r.first as Map);
    final encoded = row['photo_base64'] as String?;
    row['bytes'] = encoded == null ? null : base64Decode(encoded);
    return row;
  }

  // ---- إدارة المستخدمين (مدير فقط) ----
  Future<List<Map<String, dynamic>>> listUsers() async {
    final r =
        await _db.rpc('app_list_users', params: {'p_token': token}) as List;
    return r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> createUser(
    String userName,
    String newPin,
    String userRole,
  ) async {
    await _db.rpc(
      'app_create_user',
      params: {
        'p_token': token,
        'p_name': userName,
        'p_new_pin': newPin,
        'p_role': userRole,
      },
    );
  }

  Future<void> setUserActive(int userId, bool active) async {
    await _db.rpc(
      'app_set_user_active',
      params: {'p_token': token, 'p_user_id': userId, 'p_active': active},
    );
  }

  Future<void> resetUserPin(int userId, String newPin) async {
    await _db.rpc(
      'app_reset_user_pin',
      params: {'p_token': token, 'p_user_id': userId, 'p_new_pin': newPin},
    );
  }

  Future<void> updateUser(int userId, String name, String role) async {
    await _db.rpc(
      'app_update_user',
      params: {
        'p_token': token,
        'p_user_id': userId,
        'p_name': name,
        'p_role': role,
      },
    );
  }

  Future<void> deleteUser(int userId) async {
    await _db.rpc(
      'app_delete_user',
      params: {'p_token': token, 'p_user_id': userId},
    );
  }

  // ---- البيانات (مدير فقط): رفع، تصدير، حالة ----
  /// mode: requested | picked
  Future<int> importExport(String mode, List<Map<String, dynamic>> rows) async {
    final r = await _db.rpc(
      'app_import_export',
      params: {'p_token': token, 'p_mode': mode, 'p_rows': rows},
    );
    return (r as num).toInt();
  }

  Future<int> importBranches(List<Map<String, dynamic>> rows) async {
    final r = await _db.rpc(
      'app_import_branches',
      params: {'p_token': token, 'p_rows': rows},
    );
    return (r as num).toInt();
  }

  Future<List<Map<String, dynamic>>> barcodeConflicts(
    List<Map<String, dynamic>> rows,
  ) async {
    const chunkSize = 300;
    final conflicts = <Map<String, dynamic>>[];
    for (var start = 0; start < rows.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, rows.length);
      final result = await _db.rpc(
        'app_check_barcode_conflicts',
        params: {'p_token': token, 'p_rows': rows.sublist(start, end)},
      ) as List;
      conflicts.addAll(
        result.map((row) => Map<String, dynamic>.from(row as Map)),
      );
    }
    return conflicts;
  }

  Future<int> importItems(
    List<Map<String, dynamic>> rows, {
    List<Map<String, dynamic>> approvedConflicts = const [],
  }) async {
    final barcodes = rows.map((row) => row['barcode'] as String? ?? '').toSet();
    final approvedForBatch = approvedConflicts
        .where((conflict) => barcodes.contains(conflict['barcode']))
        .toList();
    final rpc = approvedForBatch.isEmpty
        ? 'app_import_items'
        : 'app_import_items_approved';
    final params = <String, dynamic>{'p_token': token, 'p_rows': rows};
    if (approvedForBatch.isNotEmpty) {
      params['p_approved_conflicts'] = approvedForBatch;
    }
    final r = await _db.rpc(rpc, params: params);
    return (r as num).toInt();
  }

  Future<Map<String, dynamic>> dbStatus() async {
    final r = await _db.rpc('app_db_status', params: {'p_token': token});
    return Map<String, dynamic>.from(r as Map);
  }

  /// بيجيب كل صفوف التصدير بترقيم Cursor (1000 في المرة). fn: app_export_lines | app_export_log
  Future<List<Map<String, dynamic>>> exportAll(String fn, int? days) async {
    final out = <Map<String, dynamic>>[];
    final isLines = fn == 'app_export_lines';
    Map<String, dynamic>? last;
    while (true) {
      final params = <String, dynamic>{
        'p_token': token,
        'p_days': days,
        'p_limit': 1000,
      };
      if (last != null) {
        if (isLines) {
          params['p_after_created_at'] = last['created_at'];
          params['p_after_work_id'] = last['work_id'];
          params['p_after_line_no'] = last['line_no'];
        } else {
          params['p_after_at'] = last['at'];
          params['p_after_ord'] = last['ev_ord'];
          params['p_after_id'] = last['ev_id'];
        }
      }
      final r = await _db.rpc(fn, params: params) as List;
      if (r.isEmpty) return out;
      final page = r.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      out.addAll(page);
      if (page.length < 1000) return out;
      last = page.last;
    }
  }
}
