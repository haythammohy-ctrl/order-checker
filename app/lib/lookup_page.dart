import 'package:flutter/material.dart';

import 'api.dart';
import 'strings.dart';
import 'theme.dart';

/// LOOK UP: قائمة أصناف الأوردر للبحث والانتقال لكارت صنف معيّن. بتفضل من غير الكميات المتوقعة.
class LookupPage extends StatefulWidget {
  final List<Line> lines;
  final Future<List<Line>> Function()? onRefresh;
  const LookupPage({super.key, required this.lines, this.onRefresh});

  @override
  State<LookupPage> createState() => _LookupPageState();
}

class _LookupPageState extends State<LookupPage> {
  late List<Line> _lines = widget.lines;
  String _filter = 'all';
  String _query = '';

  List<Line> get _shown => _lines.where((l) {
    if (_filter == 'pending' && l.reviewed) return false;
    if (_filter == 'short' && !l.hasShortage) return false;
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      final nq = Line.normBarcode(_query);
      if (!l.item.toLowerCase().contains(q) &&
          !l.description.toLowerCase().contains(q) &&
          !(nq.isNotEmpty && l.barcodes.any((b) => b.contains(nq)))) {
        return false;
      }
    }
    return true;
  }).toList();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Lang.i,
      builder: (context, _) {
        final shown = _shown;
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('lookup_title')),
            actions: [
              const LangButton(),
              if (widget.onRefresh != null)
                IconButton(
                  tooltip: tr('refresh'),
                  onPressed: () async {
                    final fresh = await widget.onRefresh!();
                    if (mounted) setState(() => _lines = fresh);
                  },
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Column(
                  children: [
                    TextField(
                      autofocus: false,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: tr('lookup_search'),
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Wrap(
                        spacing: 6,
                        children: [
                          for (final f in const [
                            ['all', 'lk_all'],
                            ['pending', 'lk_pending'],
                            ['short', 'lk_short'],
                          ])
                            ChoiceChip(
                              label: Text(tr(f[1])),
                              selected: _filter == f[0],
                              onSelected: (_) => setState(() => _filter = f[0]),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(top: 6, bottom: 24),
                  itemCount: shown.length,
                  itemBuilder: (c, i) {
                    final l = shown[i];
                    final st = l.hasShortage
                        ? 'st_short'
                        : (l.reviewed ? 'st_reviewed' : 'st_pending');
                    final color = l.hasShortage
                        ? warnYellow
                        : (l.reviewed ? okGreen : grayText);
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: ListTile(
                        onTap: () => Navigator.of(context).pop(l),
                        title: ltrText(
                          l.description.isEmpty ? l.item : l.description,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                          align: TextAlign.start,
                        ),
                        subtitle: ltrText(l.item, align: TextAlign.start),
                        trailing: Text(
                          tr(st),
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
