import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:order_checker/api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'orders sends the keyset cursor and returns the next page cursor',
    () async {
      final requests = <http.Request>[];
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: 'http://localhost:54321',
        publishableKey: 'test-key',
        httpClient: MockClient((request) async {
          requests.add(request);
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final firstPage = params['p_cursor_work_id'] == null;
          return http.Response(
            jsonEncode(
              firstPage
                  ? [
                      _order('work-1', '2026-01-02T00:00:00Z'),
                      _order('work-2', '2026-01-01T00:00:00Z'),
                    ]
                  : [_order('work-3', '2025-12-31T00:00:00Z')],
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
        authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      );
      Api.i.token = 'test-session-token';

      final first = await Api.i.orders(search: 'branch', limit: 1);
      expect(first.orders.map((order) => order.workId), ['work-1']);
      expect(first.hasMore, isTrue);
      expect(first.nextCursor?.workId, 'work-1');

      final second = await Api.i.orders(
        search: 'branch',
        limit: 1,
        cursor: first.nextCursor,
      );
      expect(second.orders.map((order) => order.workId), ['work-3']);
      expect(second.hasMore, isFalse);

      final firstParams = jsonDecode(requests[0].body) as Map<String, dynamic>;
      final secondParams = jsonDecode(requests[1].body) as Map<String, dynamic>;
      expect(firstParams['p_limit'], 2);
      expect(firstParams['p_search'], 'branch');
      expect(firstParams['p_cursor_work_id'], isNull);
      expect(secondParams['p_cursor_created_at'], '2026-01-02T00:00:00Z');
      expect(secondParams['p_cursor_work_id'], 'work-1');
    },
  );
}

Map<String, dynamic> _order(String workId, String createdAt) => {
  'work_id': workId,
  'order_no': workId,
  'store_name': null,
  'total_lines': 2,
  'reviewed_lines': 0,
  'shortage_lines': 0,
  'damage_lines': 0,
  'missing_lines': 0,
  'locked_by_name': null,
  'locked_by_me': false,
  'created_at': createdAt,
  'approved_at': null,
  'approved_by_name': null,
};
