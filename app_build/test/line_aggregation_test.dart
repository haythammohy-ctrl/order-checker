import 'package:flutter_test/flutter_test.dart';
import 'package:order_checker/api.dart';

void main() {
  test('parses privacy-safe shortage confirmation without exposing quantities', () {
    final result = ConfirmResult.fromJson({
      'status': 'shortage',
      'expected': 100,
      'counted_total': 80,
      'gap': 20,
      'available': 100,
    });

    expect(result.status, 'shortage');
    expect(result.clearedNf, isNull);
  });

  test('combines quantities and status for duplicate item rows', () {
    final grouped = Line.groupByItem([
      Line(
        lineNo: 20,
        item: 'SKU-A',
        description: 'Widget',
        imageUrl: '',
        barcodes: ['000123'],
        counted: 2,
        damage: 1,
        notFound: 0,
        reviewed: true,
        hasPick: true,
      ),
      Line(
        lineNo: 10,
        item: 'SKU-A',
        description: '',
        imageUrl: 'https://images.example.com/widget.jpg',
        barcodes: ['123', '456'],
        counted: 3,
        damage: 0,
        notFound: 2,
        reviewed: false,
        hasPick: false,
      ),
      Line(
        lineNo: 30,
        item: 'SKU-B',
        description: 'Other',
        imageUrl: '',
        barcodes: [],
        counted: 0,
        damage: 0,
        notFound: 0,
        reviewed: false,
        hasPick: false,
      ),
    ]);

    expect(grouped, hasLength(2));
    expect(grouped.first.lineNo, 10);
    expect(grouped.first.item, 'SKU-A');
    expect(grouped.first.description, 'Widget');
    expect(grouped.first.imageUrl, 'https://images.example.com/widget.jpg');
    expect(grouped.first.barcodes.toSet(), {'000123', '123', '456'});
    expect(grouped.first.counted, 5);
    expect(grouped.first.damage, 1);
    expect(grouped.first.notFound, 2);
    expect(grouped.first.reviewed, isFalse);
    expect(grouped.first.hasPick, isTrue);
    expect(grouped.first.pickStatus, 'Closed');
    expect(grouped.last.item, 'SKU-B');
  });

  test('reads the WMS pick status for the count card', () {
    final line = Line.fromJson({
      'line_no': 1,
      'item': 'SKU-A',
      'pick_status': 'Open',
    });

    expect(line.pickStatus, 'Open');
    expect(line.hasPick, isFalse);
  });
}
