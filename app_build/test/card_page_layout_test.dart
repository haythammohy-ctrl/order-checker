import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:order_checker/api.dart';
import 'package:order_checker/card_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('count card fits a 360px handheld viewport without overflow', (
    tester,
  ) async {
    var failHeartbeat = false;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/app_heartbeat')) {
        if (failHeartbeat) {
          return http.Response(
            '{"message":"offline"}',
            503,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          'true',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      final Object response = request.url.path.endsWith('/app_get_order_lines')
          ? [
              {
                'line_no': 1,
                'item': 'SKU-1',
                'description': 'Test item',
                'image_url': '',
                'barcodes': ['12345678'],
                'counted': 0,
                'damage': 0,
                'not_found': 0,
                'reviewed': false,
                'pick_status': 'Open',
              },
            ]
          : <Object>[];
      return http.Response(
        jsonEncode(response),
        200,
        request: request,
        headers: {'content-type': 'application/json', 'content-range': '0-0/1'},
      );
    });

    addTearDown(() async {
      client.close();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;

    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test-key',
      httpClient: client,
      accessToken: () async => 'test-access-token',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
    );
    Api.i.token = 'test-session-token';

    await tester.pumpWidget(
      MaterialApp(
        home: CardPage(
          order: OrderSummary(
            workId: 'work-1',
            orderNo: 'ORDER-1',
            storeName: 'Test store',
            total: 1,
            reviewed: 0,
            shortage: 0,
            lockedByName: null,
            lockedByMe: true,
            createdAt: '2025-01-01T00:00:00Z',
            approvedAt: null,
            approvedByName: null,
          ),
          palletNo: 'ORDER-1-00001',
        ),
      ),
    );
    for (var i = 0; i < 10 && find.byType(TextField).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '12345678');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 10 && find.text('SKU-1').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('SKU-1'), findsOneWidget);
    expect(find.textContaining('12345678'), findsOneWidget);
    expect(find.byKey(const ValueKey('quantity_picker')), findsOneWidget);
    expect(find.byKey(const ValueKey('quantity_minus')), findsOneWidget);
    expect(find.byKey(const ValueKey('quantity_plus')), findsOneWidget);
    expect(find.byKey(const ValueKey('quantity_item_0')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quantity_item_0')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('calculator_digit_2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('calculator_digit_5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('calculator_confirm')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('quantity_item_25')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quantity_plus')));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('quantity_item_26')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quantity_minus')));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('quantity_item_25')), findsOneWidget);
    expect(tester.takeException(), isNull);

    failHeartbeat = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Offline —'), findsOneWidget);
    expect(find.byType(CardPage), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('confirm_count_action')),
          )
          .onPressed,
      isNotNull,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
