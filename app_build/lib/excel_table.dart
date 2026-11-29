import 'package:material_ui/material_ui.dart';

import 'design_components.dart';
import 'strings.dart';

class ExcelTable extends StatefulWidget {
  final List<String> headers;
  final List<List<Object?>> rows;
  final ValueChanged<List<List<Object?>>>? onViewChanged;

  const ExcelTable({
    super.key,
    required this.headers,
    required this.rows,
    this.onViewChanged,
  });

  @override
  State<ExcelTable> createState() => _ExcelTableState();
}

class _ExcelTableState extends State<ExcelTable> {
  final Map<int, Set<String>> _filters = {};
  int? _sortColumn;
  bool _sortAscending = true;

  String _text(Object? value) => value == null ? '' : '$value';

  int _compare(Object? first, Object? second) {
    if (first == null || second == null) {
      return first == second ? 0 : (first == null ? -1 : 1);
    }
    if (first is num && second is num) return first.compareTo(second);
    final firstDate = DateTime.tryParse('$first');
    final secondDate = DateTime.tryParse('$second');
    if (firstDate != null && secondDate != null) {
      return firstDate.compareTo(secondDate);
    }
    return '$first'.toLowerCase().compareTo('$second'.toLowerCase());
  }

  List<List<Object?>> get _visibleRows {
    final filtered = widget.rows.where((row) {
      for (final entry in _filters.entries) {
        if (!entry.value.contains(_text(row[entry.key]))) return false;
      }
      return true;
    }).toList();
    final column = _sortColumn;
    if (column != null) {
      filtered.sort((a, b) {
        final result = _compare(a[column], b[column]);
        return _sortAscending ? result : -result;
      });
    }
    return filtered;
  }

  Future<void> _filterColumn(int column) async {
    final values = widget.rows.map((row) => _text(row[column])).toSet().toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    var query = '';
    final selected = Set<String>.of(_filters[column] ?? values);
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) {
          final visible = values.where((value) {
            return value.toLowerCase().contains(query.toLowerCase());
          }).toList();
          return AlertDialog(
            title: Text('${tr('filter')}: ${widget.headers[column]}'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    decoration: InputDecoration(
                      prefixIcon: const AppIcon(AppIcons.search),
                      hintText: tr('filter_values_search'),
                    ),
                    onChanged: (value) => updateDialog(() => query = value),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => updateDialog(() {
                        final allVisibleSelected = visible.every(
                          selected.contains,
                        );
                        if (allVisibleSelected) {
                          selected.removeAll(visible);
                        } else {
                          selected.addAll(visible);
                        }
                      }),
                      child: Text(
                        visible.every(selected.contains)
                            ? tr('clear_filter')
                            : tr('select_visible'),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 280,
                    child: ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final value = visible[index];
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            value.isEmpty ? tr('blank_value') : value,
                          ),
                          value: selected.contains(value),
                          onChanged: (checked) => updateDialog(() {
                            if (checked == true) {
                              selected.add(value);
                            } else {
                              selected.remove(value);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, values.toSet()),
                child: Text(tr('clear_filter')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, selected),
                child: Text(tr('apply')),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (result.length == values.length) {
        _filters.remove(column);
      } else {
        _filters[column] = result;
      }
      widget.onViewChanged?.call(_visibleRows);
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visibleRows;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SingleChildScrollView(
        child: DataTable(
          sortColumnIndex: _sortColumn,
          sortAscending: _sortAscending,
          columns: [
            for (var index = 0; index < widget.headers.length; index++)
              DataColumn(
                onSort: (column, ascending) => setState(() {
                  _sortColumn = column;
                  _sortAscending = ascending;
                  widget.onViewChanged?.call(_visibleRows);
                }),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.headers[index]),
                    IconButton(
                      tooltip: tr('filter_column', {
                        'column': widget.headers[index],
                      }),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _filterColumn(index),
                      icon: AppIcon(
                        AppIcons.filter,
                        size: 18,
                        color: _filters.containsKey(index)
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [for (final value in row) DataCell(Text(_text(value)))],
              ),
          ],
        ),
      ),
    );
  }
}
