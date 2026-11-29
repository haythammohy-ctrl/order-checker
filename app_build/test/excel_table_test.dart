import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_checker/excel_table.dart';
import 'package:order_checker/strings.dart';

void main() {
  testWidgets('sorts numeric columns when the header is tapped', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: ExcelTable(
              headers: ['SKU', 'Quantity'],
              rows: [
                ['A', 10],
                ['B', 2],
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Quantity'));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('B')).dy,
      lessThan(tester.getTopLeft(find.text('A')).dy),
    );
  });

  testWidgets('filters rows by selected column values', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: ExcelTable(
              headers: ['Status'],
              rows: [
                ['open'],
                ['closed'],
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip(tr('filter_column', {'column': 'Status'})));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'closed'));
    await tester.tap(find.text(tr('apply')));
    await tester.pumpAndSettle();

    expect(find.text('open'), findsOneWidget);
    expect(find.text('closed'), findsNothing);
  });
}
