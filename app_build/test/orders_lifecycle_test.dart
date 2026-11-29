import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:order_checker/api.dart';
import 'package:order_checker/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'orders polling pauses in background and while route is covered',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var listRequests = 0;
      await Supabase.initialize(
        url: 'http://localhost:54321',
        publishableKey: 'test-key',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/app_list_orders')) listRequests++;
          return http.Response(
            jsonEncode(<Object>[]),
            200,
            request: request,
            headers: {
              'content-type': 'application/json',
              'content-range': '*/0',
            },
          );
        }),
        authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      );
      Api.i.token = 'test-session-token';

      await tester.pumpWidget(const MaterialApp(home: OrdersPage()));
      await tester.pumpAndSettle();
      expect(listRequests, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(listRequests, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(listRequests, 2);

      Navigator.of(tester.element(find.byType(OrdersPage))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covered')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 60));
      expect(listRequests, 2);
    },
  );
}
