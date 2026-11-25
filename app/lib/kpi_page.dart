import 'package:flutter/material.dart';

import 'api.dart';
import 'strings.dart';

class KpiPage extends StatefulWidget {
  const KpiPage({super.key});

  @override
  State<KpiPage> createState() => _KpiPageState();
}

class _KpiPageState extends State<KpiPage> {
  DateTime _day = DateTime.now();
  late Future<List<Map<String, dynamic>>> _report;

  @override
  void initState() {
    super.initState();
    _report = Api.i.reviewerKpi(_day);
  }

  void _reload() {
    setState(() {
      _report = Api.i.reviewerKpi(_day);
    });
  }

  Future<void> _selectDay() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _day = selected;
      _report = Api.i.reviewerKpi(_day);
    });
  }

  String _dateLabel(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  String _shift(String value) => switch (value) {
    '1' => tr('shift_1'),
    '2' => tr('shift_2'),
    '3' => tr('shift_3'),
    _ => value,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Lang.i,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(tr('kpi_title')),
        actions: [
          IconButton(
            tooltip: tr('refresh'),
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _selectDay,
                icon: const Icon(Icons.calendar_today),
                label: Text('${tr('kpi_select_day')}: ${_dateLabel(_day)}'),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _report,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        snapshot.error.toString(),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                final rows = snapshot.data ?? const [];
                if (rows.isEmpty) {
                  return Center(child: Text(tr('kpi_empty')));
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${row['reviewer_name']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${tr('kpi_shift')}: ${_shift('${row['shift_no']}')}',
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Divider(height: 18),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _metric(
                                  context,
                                  Icons.view_list_outlined,
                                  tr('kpi_lines'),
                                  row['lines_counted'],
                                ),
                                _metric(
                                  context,
                                  Icons.inventory_2_outlined,
                                  tr('kpi_pieces'),
                                  row['pieces_counted'],
                                ),
                                _metric(
                                  context,
                                  Icons.local_shipping_outlined,
                                  tr('kpi_pallets'),
                                  row['pallets_used'],
                                ),
                                _metric(
                                  context,
                                  Icons.timer_outlined,
                                  tr('kpi_minutes'),
                                  row['active_minutes'],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget _metric(
    BuildContext context,
    IconData icon,
    String label,
    Object? value,
  ) => Container(
    constraints: const BoxConstraints(minWidth: 130),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            '$label: $value',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}
