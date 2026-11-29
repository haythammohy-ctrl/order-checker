import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show compute, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'api.dart';
import 'design_components.dart';
import 'excel_table.dart';
import 'export_helper.dart';
import 'lookup_page.dart';
import 'offline_queue_failure.dart';
import 'scanner_page.dart';
import 'strings.dart';
import 'theme.dart';

enum _Level { ok, warn, bad }

Uint8List? _compressDamagePhoto(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  if (image.width > 1280) {
    image = img.copyResize(image, width: 1280);
  }
  for (final quality in [78, 68, 58, 48]) {
    final compressed = Uint8List.fromList(
      img.encodeJpg(image, quality: quality),
    );
    if (compressed.length <= 400000) return compressed;
  }
  return null;
}

String _fmtTime(Object? iso) {
  if (iso == null) return '—';
  try {
    final d = DateTime.parse('$iso').toLocal();
    String t(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${t(d.month)}-${t(d.day)} ${t(d.hour)}:${t(d.minute)}';
  } catch (_) {
    return '$iso';
  }
}

/// الكارت: صنف واحد في الشاشة، عدّ أعمى (من غير المتوقع). السكانر المدمج (Keyboard wedge) بيكتب في حقل المسح.
class CardPage extends StatefulWidget {
  final OrderSummary order;
  final String palletNo;
  final VoidCallback? onClose;
  const CardPage({
    super.key,
    required this.order,
    required this.palletNo,
    this.onClose,
  });

  @override
  State<CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<CardPage> with WidgetsBindingObserver {
  static const int _maxQuantity = 1000000;

  List<Line> _lines = [];
  List<Map<String, dynamic>> _palletContents = [];
  Line? _cur;
  late String _pallet = widget.palletNo;
  bool _loading = true;
  bool _error = false;
  bool _busy = false;
  bool _cumulativeScan = false;
  bool _palletContentsError = false;
  bool _heartbeatOffline = false;
  bool _heartbeatUnverified = false;
  bool _heartbeatInFlight = false;
  bool _lockLostHandled = false;
  String? _scanCountItem;
  int _scanCount = 0;
  String? _msg;
  _Level _lvl = _Level.ok;

  // Offline queue sync
  int _offlineQueueCount = 0;
  List<OfflineQueueFailure> _offlineFailures = [];
  Timer? _syncTimer;

  final _scan = TextEditingController();
  final _qty = TextEditingController();
  final _scanFocus = FocusNode();
  final _quantityPickerController = FixedExtentScrollController();
  Timer? _focusTimer;
  Timer? _beat;
  final Set<String> _recountAsked = {};
  String? _pendingTxId;
  int _txSeq = 0;

  String get _work => widget.order.workId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _checkOfflineQueue();
    _startPeriodicSync();
    // الـ Focus لازم يفضل في حقل (المسح أو الكمية) فقط لما الشاشة الحالية تكون هي الظاهرة
    _focusTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || _loading || _busy) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (!_scanFocus.hasFocus) _refocus();
    });
    // نبلّغ السيرفر إننا لسه شغالين على الطلب (القفل بيفك بعد 10 دقايق من غير نشاط)
    _beat = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _checkHeartbeat(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkHeartbeat();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusTimer?.cancel();
    _beat?.cancel();
    _syncTimer?.cancel();
    Api.i.releaseOrder(_work).catchError((_) {}); // نفك القفل
    _scan.dispose();
    _qty.dispose();
    _scanFocus.dispose();
    _quantityPickerController.dispose();
    super.dispose();
  }

  Future<void> _checkOfflineQueue() async {
    final count = await Api.i.getOfflineQueueCount();
    final failures = await Api.i.getOfflineQueueFailures();
    if (mounted) {
      setState(() {
        _offlineQueueCount = count;
        _offlineFailures = failures;
      });
    }
  }

  Future<void> _checkHeartbeat() async {
    if (!mounted ||
        _heartbeatInFlight ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _heartbeatInFlight = true;
    try {
      final ok = await Api.i.heartbeat(_work);
      if (!mounted) return;
      if (!ok) {
        _lockLost();
        return;
      }
      if (_heartbeatOffline || _heartbeatUnverified) {
        setState(() {
          _heartbeatOffline = false;
          _heartbeatUnverified = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _heartbeatOffline = Api.i.isRetryableNetworkError(error);
        _heartbeatUnverified = !_heartbeatOffline;
      });
    } finally {
      _heartbeatInFlight = false;
    }
  }

  void _startPeriodicSync() {
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (!mounted || _busy) return;
      await _syncOfflineQueue();
    });
  }

  Future<void> _syncOfflineQueue() async {
    final previousFailures = _offlineFailures
        .map((failure) => failure.txId)
        .toSet();
    final synced = await Api.i.syncOfflineQueue();
    if (!mounted) return;
    await _checkOfflineQueue();
    if (!mounted) return;
    final newFailures = _offlineFailures
        .where((failure) => !previousFailures.contains(failure.txId))
        .length;
    if (newFailures > 0) {
      _flash(tr('offline_failed_notice', {'n': newFailures}), _Level.bad);
    } else if (synced > 0) {
      _flash(tr('synced', {'n': synced}), _Level.ok);
      await _load(); // refresh lines to reflect synced counts
    }
  }

  Future<void> _showOfflineFailures() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('offline_failed_title')),
        content: SizedBox(
          width: 420,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 400),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final failure in _offlineFailures)
                  ListTile(
                    dense: true,
                    title: Text(failure.reason),
                    subtitle: Text(failure.txId),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('close')),
          ),
        ],
      ),
    );
  }

  void _refocus() => _scanFocus.requestFocus();

  void _clearQuantity() {
    _qty.clear();
    if (_quantityPickerController.hasClients &&
        _quantityPickerController.selectedItem != 0) {
      _quantityPickerController.jumpToItem(0);
    }
  }

  void _setQuantity(int quantity, {bool movePicker = true}) {
    final value = quantity < 0
        ? 0
        : quantity > _maxQuantity
        ? _maxQuantity
        : quantity;
    final text = value == 0 ? '' : '$value';
    _qty.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (_cumulativeScan && _cur != null) {
      _scanCountItem = _cur!.item;
      _scanCount = value;
    }
    if (movePicker &&
        _quantityPickerController.hasClients &&
        _quantityPickerController.selectedItem != value) {
      _quantityPickerController.animateToItem(
        value,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  void _onQuantitySelected(int index) {
    if (index == 0) {
      _clearQuantity();
      if (_cumulativeScan && _cur != null) {
        _scanCountItem = _cur!.item;
        _scanCount = 0;
      }
      return;
    }
    _setQuantity(index, movePicker: false);
  }

  void _feedback(_Level l) {
    if (l == _Level.ok) {
      HapticFeedback.lightImpact();
      SystemSound.play(SystemSoundType.click);
    } else {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    }
  }

  void _flash(String msg, _Level lvl) {
    setState(() {
      _msg = msg;
      _lvl = lvl;
    });
    _feedback(lvl);
  }

  void _lockLost() {
    if (_lockLostHandled || !mounted) return;
    _lockLostHandled = true;
    _beat?.cancel();
    _flash(tr('lock_lost'), _Level.bad);
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final ls = await Api.i.lines(_work);
      final contents = await Api.i.palletContents(_work, _pallet);
      if (!mounted) return;
      // نبدأ على حالة "امسح الباركود": المؤشر في حقل المسح، والكارت بيظهر بعد أول مسح
      setState(() {
        _lines = ls;
        _palletContents = contents;
        _palletContentsError = false;
        _cur = null;
        _recountAsked.clear();
        _pendingTxId = null;
        _scanCountItem = null;
        _scanCount = 0;
        _clearQuantity();
      });
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        // الحقل بيتبني بعد انتهاء التحميل، فنركّز بعده
        WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
      }
    }
  }

  List<Line> get _pending => _lines.where((l) => !l.reviewed).toList();

  void _goto(Line? l) {
    setState(() {
      _cur = l;
      _pendingTxId = null;
      _clearQuantity();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
  }

  void _step(int dir) {
    final p = _pending;
    if (p.isEmpty) return;
    var idx = _cur == null ? -1 : p.indexWhere((l) => l.lineNo >= _cur!.lineNo);
    if (idx < 0) idx = dir > 0 ? -1 : 0;
    final n = p.length;
    _goto(p[(idx + dir + n * 2) % n]);
  }

  // ---------- المسح ----------
  Future<void> _onScan(String raw) async {
    final code = raw.trim();
    if (code.isEmpty) return;
    final hits = _lines.where((l) => l.matchesCode(code)).toList();
    if (hits.isEmpty) {
      setState(() => _cur = null);
      try {
        final result = await Api.i.logScanIncident(
          _work,
          incident: 'mis_pick',
          barcode: code,
          quantity: 1,
        );
        if (!mounted) return;
        if (result['status'] == 'ok') {
          _flash(tr('mis_pick_logged', {'c': code}), _Level.warn);
          await _refreshPalletContents();
        } else {
          _flash(tr('scan_incident_error'), _Level.bad);
        }
      } catch (_) {
        if (mounted) _flash(tr('scan_incident_error'), _Level.bad);
      }
      _refocus();
      return;
    }
    final l = hits.firstWhere(
      (line) => !line.reviewed || line.hasShortage,
      orElse: () => hits.first,
    );
    final previous = _scanCountItem == l.item ? _scanCount : 0;
    _goto(l);
    if (_cumulativeScan && (!l.reviewed || l.hasShortage)) {
      final next = previous + 1;
      _scanCountItem = l.item;
      _scanCount = next;
      if (next <= _maxQuantity) {
        _setQuantity(next);
      } else {
        _flash(tr('qty_limit'), _Level.warn);
      }
    }
    if (l.reviewed && !l.hasShortage) {
      _flash(tr('already_done'), _Level.warn);
    } else {
      setState(() => _msg = null);
      _feedback(_Level.ok);
    }
  }

  Future<void> _camera() async {
    final code = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScannerPage()));
    if (code != null && mounted) await _onScan(code);
  }

  // ---------- تأكيد الكمية ----------
  String _nextTxId() =>
      '${_work}_${DateTime.now().microsecondsSinceEpoch}_${++_txSeq}';

  Future<void> _confirm() async {
    final l = _cur;
    if (l == null || _busy) return;
    final t = _qty.text.trim();
    if (t.isEmpty) {
      _flash(tr('enter_qty'), _Level.warn);
      return;
    }
    final q = int.tryParse(t);
    if (q == null || q < 0) {
      _flash(tr('enter_qty'), _Level.warn);
      return;
    }
    await _submit(l, q);
  }

  Future<void> _submit(
    Line l,
    int q, {
    int nf = 0,
    int dmg = 0,
    String? damageReason,
    Uint8List? damagePhoto,
  }) async {
    setState(() => _busy = true);
    _pendingTxId ??= _nextTxId();
    final txId = _pendingTxId!;
    final isRecount = _recountAsked.contains(l.item);
    try {
      final r = await Api.i.confirm(
        _work,
        l.item,
        q,
        nf: nf,
        damage: dmg,
        txId: txId,
        recount: isRecount,
      );
      if (!mounted) return;
      switch (r.status) {
        case 'ok':
          _pendingTxId = null;
          _recountAsked.remove(l.item);
          var evidenceError = false;
          if (dmg > 0) {
            try {
              await Api.i.attachDamagePhoto(
                work: _work,
                lineNo: l.lineNo,
                pallet: _pallet,
                reason: damageReason!,
                bytes: damagePhoto,
              );
            } catch (_) {
              evidenceError = true;
            }
          }
          await _afterOk(l, q, nf, dmg, r);
          if (evidenceError && mounted) {
            _flash(tr('damage_photo_save_failed'), _Level.bad);
          }
        case 'offline_queued':
          _pendingTxId = null;
          _recountAsked.remove(l.item);
          await _checkOfflineQueue();
          await _afterOk(l, q, nf, dmg, r);
          _flash(tr('offline_queued'), _Level.warn);
        case 'over':
          _pendingTxId = null;
          if (await _confirmOverPick(1) && mounted) {
            try {
              final result = await Api.i.logScanIncident(
                _work,
                incident: 'over_pick',
                item: l.item,
                quantity: 1,
              );
              if (!mounted) return;
              _flash(
                result['status'] == 'ok'
                    ? tr('over_pick_logged', {'n': 1})
                    : tr('scan_incident_error'),
                result['status'] == 'ok' ? _Level.warn : _Level.bad,
              );
            } catch (_) {
              if (mounted) _flash(tr('scan_incident_error'), _Level.bad);
            }
          } else if (mounted) {
            _flash(tr('over_alert'), _Level.bad);
          }
        case 'recount_required':
        case 'recount':
          _pendingTxId = null;
          _recountAsked.add(l.item);
          _clearQuantity();
          _flash(tr('recount_prompt'), _Level.warn);
          WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
        case 'shortage':
          _pendingTxId = null;
          final alloc = await _shortageSheet();
          if (alloc != null && mounted) {
            _recountAsked.add(l.item);
            await _submit(
              l,
              q,
              nf: alloc.notFound,
              dmg: alloc.damage,
              damageReason: alloc.reason,
              damagePhoto: alloc.photo,
            );
          }
        case 'locked':
          _pendingTxId = null;
          _lockLost();
        case 'approved':
          _pendingTxId = null;
          _flash(tr('approved_already'), _Level.warn);
          Future.delayed(const Duration(milliseconds: 400), () {
            if (mounted) Navigator.of(context).maybePop();
          });
        case 'no_pallet':
          // البالتة المفتوحة اتقفلت من مكان تاني: نفتح/نجيب واحدة ونعيد المحاولة مرة بنفس txId
          final o = await Api.i.openOrder(_work);
          if (o['status'] == 'ok' && mounted) {
            setState(() => _pallet = o['pallet_no'] as String);
            await _submit(l, q, nf: nf, dmg: dmg);
          } else {
            _flash(tr('save_err'), _Level.bad);
          }
        default:
          _pendingTxId = null;
          _flash(tr('save_err'), _Level.bad);
      }
    } catch (_) {
      // نبقي _pendingTxId كما هو حتى لا يتكرر العدّ عند إعادة المحاولة بعد انقطاع الشبكة
      if (mounted) _flash(tr('save_err'), _Level.bad);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterOk(Line l, int q, int nf, int dmg, ConfirmResult r) async {
    final cleared = r.clearedNf ?? 0;
    setState(() {
      l.counted += q;
      l.notFound = l.notFound - cleared + nf;
      l.damage += dmg;
      l.reviewed = true; // السيرفر مبيقبلش إلا لما الكمية كلها تتحسب
      _cur = null; // نرجع لحالة المسح، والمؤشر يروح لحقل السكان للصنف اللي بعده
      _clearQuantity();
      _scan.clear();
    });
    if (_scanCountItem == l.item) {
      _scanCountItem = null;
      _scanCount = 0;
    }
    _flash(
      cleared > 0
          ? tr('saved_clear_nf', {'n': cleared})
          : (nf + dmg > 0 ? tr('saved_short') : tr('saved')),
      _Level.ok,
    );
    await _refreshPalletContents();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
  }

  Future<bool> _confirmOverPick(int quantity) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: AlertDialog(
          title: Text(tr('over_pick_title')),
          content: Text(tr('over_pick_confirm', {'n': quantity})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('record_incident')),
            ),
          ],
        ),
      ),
    );
    return confirmed == true;
  }

  Future<void> _refreshPalletContents() async {
    try {
      final contents = await Api.i.palletContents(_work, _pallet);
      if (mounted) {
        setState(() {
          _palletContents = contents;
          _palletContentsError = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _palletContentsError = true);
    }
  }

  void _adjustQuantity(int amount) {
    final current = int.tryParse(_qty.text.trim()) ?? 0;
    final next = current + amount;
    if (next > _maxQuantity) {
      _flash(tr('qty_limit'), _Level.warn);
      return;
    }
    if (next <= 0) {
      _clearQuantity();
    } else {
      _setQuantity(next);
    }
  }

  Future<void> _openQuantityCalculator() async {
    if (_busy) return;
    var value = _qty.text;
    String? error;
    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) {
          void addDigit(String digit) {
            final parsed = int.tryParse('$value$digit');
            if (parsed == null || parsed > _maxQuantity) {
              updateDialog(() => error = tr('qty_limit'));
              return;
            }
            updateDialog(() {
              value = '$parsed';
              error = null;
            });
          }

          final digits = [
            for (var digit = 1; digit <= 9; digit++) '$digit',
            'clear',
            '0',
            'backspace',
          ];

          return Directionality(
            textDirection: Lang.i.dir,
            child: AlertDialog(
              title: Text(tr('quantity_calculator')),
              content: SizedBox(
                width: 280,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        value.isEmpty ? '0' : value,
                        key: const ValueKey('calculator_display'),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 224,
                      child: GridView.count(
                        crossAxisCount: 3,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                        childAspectRatio: 1.65,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          for (final digit in digits)
                            if (digit == 'clear')
                              IconButton(
                                key: const ValueKey('calculator_clear'),
                                tooltip: tr('qty_clear'),
                                onPressed: () => updateDialog(() {
                                  value = '';
                                  error = null;
                                }),
                                icon: const AppIcon(AppIcons.clear),
                              )
                            else if (digit == 'backspace')
                              IconButton(
                                key: const ValueKey('calculator_backspace'),
                                tooltip: tr('qty_delete'),
                                onPressed: value.isEmpty
                                    ? null
                                    : () => updateDialog(() {
                                        value = value.substring(
                                          0,
                                          value.length - 1,
                                        );
                                        error = null;
                                      }),
                                icon: const AppIcon(AppIcons.backspace),
                              )
                            else
                              FilledButton(
                                key: ValueKey('calculator_digit_$digit'),
                                onPressed: () => addDigit(digit),
                                child: Text(
                                  digit,
                                  style: const TextStyle(fontSize: 20),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(tr('cancel')),
                ),
                FilledButton(
                  key: const ValueKey('calculator_confirm'),
                  onPressed: value.isEmpty
                      ? null
                      : () => Navigator.pop(dialogContext, int.parse(value)),
                  child: Text(tr('confirm_qty')),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (selected != null && mounted) _setQuantity(selected);
  }

  Widget _quantitySelector() {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: 72,
        child: Row(
          children: [
            Tooltip(
              message: tr('qty_decrease'),
              child: IconButton.filledTonal(
                key: const ValueKey('quantity_minus'),
                onPressed: _busy ? null : () => _adjustQuantity(-1),
                icon: const AppIcon(AppIcons.minus),
              ),
            ),
            Expanded(
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: ListWheelScrollView.useDelegate(
                  key: const ValueKey('quantity_picker'),
                  controller: _quantityPickerController,
                  itemExtent: 64,
                  diameterRatio: 2.2,
                  perspective: 0.003,
                  squeeze: 1.1,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: _onQuantitySelected,
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: _maxQuantity + 1,
                    builder: (context, index) {
                      final isCalculator = index == 0 && _qty.text.isEmpty;
                      return Center(
                        child: InkWell(
                          key: ValueKey('quantity_item_$index'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: index == 0
                              ? _openQuantityCalculator
                              : () => _setQuantity(index),
                          child: SizedBox(
                            width: 58,
                            height: 62,
                            child: Center(
                              child: isCalculator
                                  ? AppIcon(
                                      AppIcons.calculator,
                                      size: 38,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    )
                                  : Text(
                                      index == 0 ? '0' : '$index',
                                      style: TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w800,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            Tooltip(
              message: tr('qty_increase'),
              child: IconButton.filledTonal(
                key: const ValueKey('quantity_plus'),
                onPressed: _busy ? null : () => _adjustQuantity(1),
                icon: const AppIcon(AppIcons.add),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleCumulativeScan() {
    setState(() => _cumulativeScan = !_cumulativeScan);
    if (_cumulativeScan && _cur != null) {
      _scanCountItem = _cur!.item;
      _scanCount = int.tryParse(_qty.text.trim()) ?? 0;
    } else {
      _scanCountItem = null;
      _scanCount = 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
  }

  /// نافذة الناقص: تدخل الكمية التالفة فقط؛ NOT FOUND يُحسَب بالسيرفر.
  Future<_ShortageAllocation?> _shortageSheet() {
    return showModalBottomSheet<_ShortageAllocation>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: const _ShortageSheet(),
        ),
      ),
    );
  }

  // ---------- البالتات ----------
  Future<void> _newPallet() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: Lang.i.dir,
          child: AlertDialog(
            title: Text(tr('new_pallet')),
            content: Text(tr('new_pallet_confirm')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('new_pallet')),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final r = await Api.i.newPallet(_work);
      if (!mounted) return;
      switch (r['status']) {
        case 'ok':
          setState(() => _pallet = r['pallet_no'] as String);
          await _refreshPalletContents();
          _flash(tr('pallet_opened', {'p': r['pallet_no']}), _Level.ok);
        case 'empty':
          _flash(tr('pallet_empty'), _Level.warn);
        case 'locked':
          _lockLost();
        default:
          _flash(tr('save_err'), _Level.bad);
      }
    } catch (_) {
      if (mounted) _flash(tr('save_err'), _Level.bad);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reopenLastPallet() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await Api.i.reopenLastPallet(_work);
      if (!mounted) return;
      switch (result['status']) {
        case 'ok':
          setState(() => _pallet = result['pallet_no'] as String);
          await _refreshPalletContents();
          _flash(tr('pallet_reopened', {'p': result['pallet_no']}), _Level.ok);
        case 'window_expired':
          _flash(tr('pallet_reopen_expired'), _Level.warn);
        case 'current_pallet_not_empty':
          _flash(tr('pallet_reopen_not_empty'), _Level.warn);
        case 'no_closed_pallet':
          _flash(tr('pallet_reopen_none'), _Level.warn);
        case 'locked':
          _lockLost();
        default:
          _flash(tr('save_err'), _Level.bad);
      }
    } catch (_) {
      if (mounted) _flash(tr('save_err'), _Level.bad);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoLastCount() async {
    final line = _cur;
    if (line == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await Api.i.undoLastCount(
        _work,
        line.item,
        txId: _nextTxId(),
      );
      if (!mounted) return;
      if (result['status'] != 'ok') {
        _flash(
          result['status'] == 'no_count'
              ? tr('undo_none')
              : result['status'] == 'locked'
              ? tr('lock_lost')
              : tr('save_err'),
          _Level.warn,
        );
        return;
      }
      final refreshed = await Api.i.lines(_work);
      if (!mounted) return;
      final updated = refreshed.firstWhere(
        (candidate) => candidate.item == line.item,
        orElse: () => line,
      );
      setState(() {
        _lines = refreshed;
        _cur = updated;
        _clearQuantity();
        _pendingTxId = null;
        _recountAsked.remove(line.item);
        _scanCountItem = null;
        _scanCount = 0;
      });
      await _refreshPalletContents();
      _flash(tr('undo_done'), _Level.ok);
      WidgetsBinding.instance.addPostFrameCallback((_) => _refocus());
    } catch (_) {
      if (mounted) _flash(tr('save_err'), _Level.bad);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveOrder() async {
    if (!Api.i.isAdmin || _pending.isNotEmpty || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: AlertDialog(
          title: Text(tr('approve_order')),
          content: Text(tr('approve_order_confirm')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('approve_order')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      final result = await Api.i.approveOrder(_work);
      if (!mounted) return;
      if (result['status'] == 'ok') {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('approved_success'))));
        if (widget.onClose != null) {
          widget.onClose!();
        } else {
          Navigator.of(context).pop();
        }
        return;
      }
      final message = switch (result['status']) {
        'locked' => tr('approve_locked'),
        'incomplete' => tr('approve_incomplete'),
        'already_approved' => tr('approved_already'),
        _ => tr('save_err'),
      };
      _flash(message, _Level.warn);
    } catch (_) {
      if (mounted) _flash(tr('save_err'), _Level.bad);
    }
  }

  Future<List<Map<String, dynamic>>> _palletRows() async {
    try {
      return await Api.i.palletSummary(_work);
    } catch (_) {
      return [];
    }
  }

  num _packedQty(Map<String, dynamic> row) {
    final reviewed = (row['reviewed_qty'] as num?) ?? 0;
    final damage = (row['damage_qty'] as num?) ?? 0;
    final notFound = (row['not_found_qty'] as num?) ?? 0;
    return reviewed - damage - notFound;
  }

  String _shortageReason(Map<String, dynamic> row) {
    final dmg = (row['damage_qty'] as num?) ?? 0;
    final nf = (row['not_found_qty'] as num?) ?? 0;
    final sh = (row['shortage_qty'] as num?) ?? 0;
    final reasons = <String>[
      if (dmg > 0) tr('damage_qty_reason', {'n': dmg}),
      if (nf > 0) tr('not_found_qty_reason', {'n': nf}),
      if (sh > 0) tr('shortage_qty_reason', {'n': sh}),
    ];
    return reasons.join(', ');
  }

  Future<void> _printPalletLabel(
    String palletNo,
    List<Map<String, dynamic>> details,
  ) async {
    final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
    final font = pw.Font.ttf(fontData);
    final pdf = pw.Document();
    final contents = details.where((row) => row['pallet_no'] == palletNo);
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat(
          100 * PdfPageFormat.mm,
          150 * PdfPageFormat.mm,
        ),
        margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        build: (_) => [
          pw.Center(
            child: pw.Text(
              tr('pallet_manifest'),
              style: pw.TextStyle(font: font, fontSize: 16),
            ),
          ),
          pw.SizedBox(height: 8),
          pw.BarcodeWidget(
            data: palletNo,
            barcode: pw.Barcode.code128(),
            width: 280,
            height: 72,
            drawText: false,
          ),
          pw.SizedBox(height: 4),
          pw.Center(
            child: pw.Text(
              palletNo,
              style: pw.TextStyle(
                font: font,
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.Divider(),
          ...contents.map(
            (row) => pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 3),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    '${row['item']}  ×  ${_packedQty(row)}',
                    style: pw.TextStyle(
                      font: font,
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if ('${row['description']}'.isNotEmpty)
                    pw.Text(
                      '${row['description']}',
                      style: pw.TextStyle(font: font, fontSize: 9),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  Future<void> _showPallets() async {
    final rows = await _palletRows();
    final details = await Api.i.palletDetail(_work);
    if (!mounted) return;
    final totalHeaders = [
      tr('pallet'),
      tr('pallet_status'),
      tr('pallet_units'),
      tr('pallet_line_count'),
      tr('pallet_created_at'),
      tr('pallet_closed_at'),
    ];
    final totalRows = rows
        .map(
          (p) => <Object?>[
            p['pallet_no'],
            p['status'],
            p['units'],
            p['line_count'],
            _fmtTime(p['created_at']),
            _fmtTime(p['closed_at']),
          ],
        )
        .toList();
    final detailHeaders = [
      tr('pallet'),
      tr('pallet_status'),
      tr('rep_line'),
      'SKU',
      tr('slip_barcode'),
      tr('slip_description'),
      tr('rep_requested'),
      tr('rep_picked'),
      tr('rep_packed'),
      tr('slip_shortage'),
    ];
    final detailRows = details
        .map(
          (r) => <Object?>[
            r['pallet_no'],
            r['pallet_status'],
            r['line_no'],
            r['item'],
            r['barcode'],
            r['description'],
            r['requested_qty'],
            r['picked_qty'],
            _packedQty(r),
            _shortageReason(r),
          ],
        )
        .toList();
    var visibleTotalRows = totalRows;
    var visibleDetailRows = detailRows;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('pallets'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PopupMenuButton<String>(
                    tooltip: tr('print_label'),
                    onSelected: (palletNo) =>
                        _printPalletLabel(palletNo, details),
                    itemBuilder: (_) => rows
                        .map(
                          (row) => PopupMenuItem(
                            value: '${row['pallet_no']}',
                            child: Text('${row['pallet_no']}'),
                          ),
                        )
                        .toList(),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const AppIcon(AppIcons.print),
                          const SizedBox(width: 8),
                          Text(tr('print_label')),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: DefaultTabController(
                    length: 2,
                    child: Column(
                      children: [
                        TabBar(
                          tabs: [
                            Tab(text: tr('pallet_totals')),
                            Tab(text: tr('pallet_details')),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: TabBarView(
                            children: [
                              Column(
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => saveXlsx(
                                      fileName:
                                          'pallet_totals_${widget.order.orderNo}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
                                      headers: totalHeaders,
                                      rows: visibleTotalRows,
                                    ),
                                    icon: const AppIcon(AppIcons.table),
                                    label: Text(tr('export_excel')),
                                  ),
                                  const SizedBox(height: 8),
                                  Expanded(
                                    child: ExcelTable(
                                      headers: totalHeaders,
                                      rows: totalRows,
                                      onViewChanged: (visible) =>
                                          visibleTotalRows = visible,
                                    ),
                                  ),
                                ],
                              ),
                              Column(
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => saveXlsx(
                                      fileName:
                                          'pallet_details_${widget.order.orderNo}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
                                      headers: detailHeaders,
                                      rows: visibleDetailRows,
                                    ),
                                    icon: const AppIcon(AppIcons.table),
                                    label: Text(tr('export_excel')),
                                  ),
                                  const SizedBox(height: 8),
                                  Expanded(
                                    child: ExcelTable(
                                      headers: detailHeaders,
                                      rows: detailRows,
                                      onViewChanged: (visible) =>
                                          visibleDetailRows = visible,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showDamagePhotos() async {
    try {
      final photos = await Api.i.damagePhotos(_work);
      if (!mounted) return;
      if (photos.isEmpty) {
        _flash(tr('damage_photos_empty'), _Level.warn);
        return;
      }
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => Directionality(
          textDirection: Lang.i.dir,
          child: SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.75,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      tr('damage_report'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: photos.length,
                      itemBuilder: (context, index) {
                        final photo = photos[index];
                        return ListTile(
                          leading: AppIcon(
                            photo['has_photo'] == true
                                ? AppIcons.image
                                : AppIcons.notes,
                          ),
                          title: Text(
                            '${photo['item']} · ${photo['reason']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            tr('damage_photo_by', {
                              'name': photo['checker_name'],
                              'time': _fmtTime(photo['created_at']),
                            }),
                          ),
                          trailing: photo['has_photo'] == true
                              ? const AppIcon(AppIcons.open)
                              : null,
                          onTap: photo['has_photo'] == true
                              ? () => _viewDamagePhoto(
                                  (photo['id'] as num).toInt(),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) _flash(tr('report_unavailable'), _Level.bad);
    }
  }

  Future<void> _viewDamagePhoto(int id) async {
    try {
      final photo = await Api.i.damagePhoto(id);
      final bytes = photo['bytes'] as Uint8List?;
      if (!mounted || bytes == null) return;
      showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: InteractiveViewer(
              child: Image.memory(bytes, cacheWidth: 1000, fit: BoxFit.contain),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) _flash(tr('report_unavailable'), _Level.bad);
    }
  }

  // ---------- LOOK UP ----------
  Future<void> _lookup() async {
    final l = await Navigator.of(context).push<Line>(
      MaterialPageRoute(
        builder: (_) => LookupPage(
          lines: _lines,
          onRefresh: () async {
            try {
              final refreshed = await Api.i.lines(_work);
              if (mounted) setState(() => _lines = refreshed);
              return refreshed;
            } catch (_) {
              if (mounted) _flash(tr('orders_err'), _Level.bad);
              return _lines;
            }
          },
        ),
      ),
    );
    if (l != null && mounted) _goto(l);
  }

  // ---------- التقرير ----------
  Future<void> _invoice() async {
    List<Map<String, dynamic>> report;
    try {
      report = await Api.i.shortageSlip(_work);
    } catch (error) {
      if (!mounted) return;
      _flash(
        error.toString().contains('order_not_approved')
            ? tr('slip_requires_approval')
            : tr('report_unavailable'),
        _Level.bad,
      );
      return;
    }
    if (!mounted) return;
    final headers = [
      tr('slip_item'),
      tr('slip_description'),
      tr('slip_location'),
      tr('slip_barcode'),
      tr('slip_shortage'),
      tr('slip_damage'),
      tr('slip_not_found'),
    ];
    final rows = report
        .map(
          (r) => <Object?>[
            r['item'],
            r['description'],
            r['location'],
            r['barcode'],
            r['shortage_qty'],
            r['damage_qty'],
            r['not_found_qty'],
          ],
        )
        .toList();
    var visibleRows = rows;

    Future<void> printPdf() async {
      final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      final font = pw.Font.ttf(fontData);
      final pdf = pw.Document();
      num qty(List<Object?> row, int index) => (row[index] as num?) ?? 0;
      final total = visibleRows.fold<num>(
        0,
        (sum, row) => sum + qty(row, 4) + qty(row, 5) + qty(row, 6),
      );
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          theme: pw.ThemeData.withFont(base: font),
          textDirection: pw.TextDirection.rtl,
          build: (_) => [
            pw.Text(
              'talabat',
              style: pw.TextStyle(
                font: font,
                fontSize: 24,
                color: PdfColor.fromInt(0xfff27a21),
                fontWeight: pw.FontWeight.bold,
              ),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              tr('slip_order', {'order': widget.order.orderNo}),
              style: pw.TextStyle(font: font, fontSize: 16),
              textAlign: pw.TextAlign.right,
            ),
            pw.Text(
              tr('slip_store', {'store': widget.order.storeName ?? '-'}),
              style: pw.TextStyle(font: font),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: headers,
              data: visibleRows
                  .map((row) => row.map((value) => '$value').toList())
                  .toList(),
              headerStyle: pw.TextStyle(
                font: font,
                fontWeight: pw.FontWeight.bold,
              ),
              cellStyle: pw.TextStyle(font: font, fontSize: 9),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              tr('slip_total', {'n': total}),
              style: pw.TextStyle(font: font, fontWeight: pw.FontWeight.bold),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 24),
            pw.Text(
              tr('slip_supervisor_sign'),
              style: pw.TextStyle(font: font, fontSize: 12),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 20),
            pw.Text(
              tr('slip_loader_sign'),
              style: pw.TextStyle(font: font, fontSize: 12),
              textAlign: pw.TextAlign.right,
            ),
          ],
        ),
      );
      await Printing.layoutPdf(onLayout: (_) async => pdf.save());
    }

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.max,
              children: [
                Text(
                  tr('slip_title'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ExcelTable(
                    headers: headers,
                    rows: rows,
                    onViewChanged: (visible) => visibleRows = visible,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => saveXlsx(
                        fileName:
                            'invoice_${widget.order.orderNo}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
                        headers: headers,
                        rows: visibleRows,
                      ),
                      icon: const AppIcon(AppIcons.table),
                      label: Text(tr('export_excel')),
                    ),
                    OutlinedButton.icon(
                      onPressed: printPdf,
                      icon: const AppIcon(AppIcons.filePdf),
                      label: Text(tr('print_pdf')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _report() async {
    final report = await Api.i.orderReport(_work);
    if (!mounted) return;
    final headers = <String>[
      tr('rep_line'),
      'Item',
      tr('slip_description'),
      tr('slip_barcode'),
      tr('rep_requested'),
      tr('rep_picked'),
      tr('rep_packed'),
      tr('slip_damage'),
      tr('slip_not_found'),
      tr('slip_shortage'),
      tr('rep_reviewed'),
      tr('rep_status'),
    ];
    final reportRows = report
        .map(
          (r) => <Object?>[
            r['line_no'],
            r['item'],
            r['description'],
            r['barcode'],
            r['requested_qty'],
            r['picked_qty'],
            r['packed_qty'],
            r['damage_qty'],
            r['not_found_qty'],
            r['shortage_qty'],
            r['reviewed_qty'],
            r['status'],
          ],
        )
        .toList();
    var visibleReportRows = reportRows;
    Future<void> export() async {
      await saveXlsx(
        fileName:
            'order_${widget.order.orderNo}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
        headers: headers,
        rows: visibleReportRows,
      );
    }

    Future<void> printPdf() async {
      final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      final font = pw.Font.ttf(fontData);
      final pdf = pw.Document();
      num quantityAt(List<Object?> row, int index) => (row[index] as num?) ?? 0;
      String commentFor(num dmg, num nf, num rem) {
        final reasons = <String>[
          if (dmg > 0) tr('damage_qty_reason', {'n': dmg}),
          if (nf > 0) tr('not_found_qty_reason', {'n': nf}),
          if (rem > 0) tr('shortage_qty_reason', {'n': rem}),
        ];
        return reasons.join(', ');
      }

      final shortRows = visibleReportRows
          .where(
            (r) =>
                quantityAt(r, 9) > 0 ||
                quantityAt(r, 7) > 0 ||
                quantityAt(r, 8) > 0,
          )
          .toList();
      final totalQty = shortRows.fold<num>(
        0,
        (sum, r) =>
            sum + quantityAt(r, 9) + quantityAt(r, 7) + quantityAt(r, 8),
      );
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          theme: pw.ThemeData.withFont(base: font),
          textDirection: pw.TextDirection.rtl,
          build: (ctx) => [
            pw.Text(
              'talabat',
              style: pw.TextStyle(
                font: font,
                fontSize: 24,
                color: PdfColor.fromInt(0xfff27a21),
                fontWeight: pw.FontWeight.bold,
              ),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              tr('slip_order', {'order': widget.order.orderNo}),
              style: pw.TextStyle(font: font, fontSize: 16),
              textAlign: pw.TextAlign.right,
            ),
            pw.Text(
              tr('slip_store', {'store': widget.order.storeName ?? '-'}),
              style: pw.TextStyle(font: font),
              textAlign: pw.TextAlign.right,
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: [
                tr('slip_item'),
                tr('slip_description'),
                tr('slip_barcode'),
                tr('slip_shortage'),
                tr('damage_reason'),
              ],
              data: shortRows.map((r) {
                final dmg = quantityAt(r, 7);
                final nf = quantityAt(r, 8);
                final rem = quantityAt(r, 9);
                return [
                  '${r[1]}',
                  '${r[2]}',
                  '${r[3]}',
                  '${rem + dmg + nf}',
                  commentFor(dmg, nf, rem),
                ];
              }).toList(),
              headerStyle: pw.TextStyle(
                font: font,
                fontWeight: pw.FontWeight.bold,
              ),
              cellStyle: pw.TextStyle(font: font, fontSize: 9),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              tr('slip_total', {'n': totalQty}),
              style: pw.TextStyle(font: font, fontWeight: pw.FontWeight.bold),
              textAlign: pw.TextAlign.right,
            ),
          ],
        ),
      );
      await Printing.layoutPdf(onLayout: (_) async => pdf.save());
    }

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ExcelTable(
                    headers: headers,
                    rows: reportRows,
                    onViewChanged: (visible) => visibleReportRows = visible,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: export,
                      icon: const AppIcon(AppIcons.table),
                      label: Text(tr('export_excel')),
                    ),
                    OutlinedButton.icon(
                      onPressed: printPdf,
                      icon: const AppIcon(AppIcons.filePdf),
                      label: Text(tr('print_pdf')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color get _bannerBg => switch (_lvl) {
    _Level.ok => okGreen,
    _Level.warn => warnYellow,
    _Level.bad => badRed,
  };
  Color get _bannerFg => _lvl == _Level.warn ? maroon : Colors.white;

  Widget _statusChip(
    String label,
    AppIconData icon,
    Color foreground,
    Color background,
  ) => Container(
    constraints: const BoxConstraints(minHeight: 36),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(icon, size: 17, color: foreground),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  Widget _connectionStatusBar() {
    final offline = _heartbeatOffline || _offlineQueueCount > 0;
    final lockUnverified = _heartbeatOffline || _heartbeatUnverified;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _statusChip(
            tr(offline ? 'status_offline' : 'status_online'),
            offline ? AppIcons.wifiSlash : AppIcons.wifi,
            offline ? badRed : okGreen,
            offline ? badRedPale : okGreenPale,
          ),
          _statusChip(
            tr('status_queue', {'n': _offlineQueueCount}),
            AppIcons.database,
            primaryBlue,
            primaryBlue.withValues(alpha: 0.1),
          ),
          _statusChip(
            tr(
              lockUnverified ? 'status_lock_unverified' : 'status_lock_active',
            ),
            lockUnverified ? AppIcons.warning : AppIcons.checkCircle,
            lockUnverified ? badRed : okGreen,
            lockUnverified ? badRedPale : okGreenPale,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Lang.i,
      builder: (context, _) {
        final total = _lines.length;
        final reviewed = _lines.where((l) => l.reviewed).length;
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: 64,
            leading: widget.onClose == null
                ? null
                : IconButton(
                    tooltip: tr('close'),
                    onPressed: widget.onClose,
                    icon: const AppIcon(AppIcons.close),
                  ),
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ltrText(
                    widget.order.orderNo,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    widget.order.storeName ?? tr('branch_unknown'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              const LangButton(),
              IconButton(
                tooltip: tr('refresh'),
                onPressed: _loading || _busy ? null : _load,
                icon: const AppIcon(AppIcons.refresh),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'report') _report();
                  if (v == 'pallets') _showPallets();
                  if (v == 'camera') _camera();
                  if (v == 'refresh') _load();
                  if (v == 'approve') _approveOrder();
                  if (v == 'invoice') _invoice();
                  if (v == 'damage_photos') _showDamagePhotos();
                  if (v == 'sync') _syncOfflineQueue();
                  if (v == 'offline_failures') _showOfflineFailures();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'report', child: Text(tr('report'))),
                  PopupMenuItem(
                    value: 'invoice',
                    child: Text(tr('print_slip')),
                  ),
                  PopupMenuItem(
                    value: 'damage_photos',
                    child: Text(tr('damage_photos')),
                  ),
                  PopupMenuItem(value: 'pallets', child: Text(tr('pallets'))),
                  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows)
                    PopupMenuItem(
                      value: 'camera',
                      child: Text(tr('camera_scan')),
                    ),
                  PopupMenuItem(value: 'refresh', child: Text(tr('refresh'))),
                  if (_offlineQueueCount > 0)
                    PopupMenuItem(
                      value: 'sync',
                      child: Text(tr('sync_now', {'n': _offlineQueueCount})),
                    ),
                  if (_offlineFailures.isNotEmpty)
                    PopupMenuItem(
                      value: 'offline_failures',
                      child: Text(
                        tr('offline_failed_count', {
                          'n': _offlineFailures.length,
                        }),
                      ),
                    ),
                  if (Api.i.isAdmin && _lines.isNotEmpty && _pending.isEmpty)
                    PopupMenuItem(
                      value: 'approve',
                      child: Text(tr('approve_order')),
                    ),
                ],
              ),
            ],
          ),
          body: SafeArea(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error
                ? Center(child: Text(tr('orders_err')))
                : Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      children: [
                        _connectionStatusBar(),
                        Row(
                          children: [
                            const AppIcon(AppIcons.inventory, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: ltrText(
                                _pallet,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                                align: TextAlign.start,
                              ),
                            ),
                            ltrText(
                              '$reviewed / $total',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                            IconButton(
                              tooltip: tr('new_pallet'),
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 48,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: _busy ? null : _newPallet,
                              icon: const AppIcon(AppIcons.add, size: 20),
                            ),
                            IconButton(
                              tooltip: tr('reopen_last_pallet'),
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 48,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: _busy ? null : _reopenLastPallet,
                              icon: const AppIcon(AppIcons.undo, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: total == 0 ? 0 : reviewed / total,
                        ),
                        if (_heartbeatOffline || _heartbeatUnverified)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: warnYellow,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              tr(
                                _heartbeatOffline
                                    ? 'heartbeat_offline'
                                    : 'heartbeat_unverified',
                              ),
                              style: const TextStyle(
                                color: maroon,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: AnimatedOpacity(
                            opacity: _msg == null ? 0 : 1,
                            duration: const Duration(milliseconds: 120),
                            child: Container(
                              alignment: AlignmentDirectional.centerStart,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              decoration: BoxDecoration(
                                color: _msg == null
                                    ? Colors.transparent
                                    : _bannerBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: _msg == null
                                  ? const SizedBox.shrink()
                                  : Text(
                                      _msg!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _bannerFg,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                        _palletContentsStrip(),
                        const SizedBox(height: 6),
                        Expanded(child: _cur == null ? _idle() : _card(_cur!)),
                        const SizedBox(height: 8),
                        _actions(),
                        const SizedBox(height: 8),
                        // حقل المسح: السكانر بيكتب فيه ويبعت Enter. من غير كيبورد على الشاشة.
                        TextField(
                          controller: _scan,
                          focusNode: _scanFocus,
                          autofocus: true,
                          keyboardType: TextInputType.none,
                          decoration: InputDecoration(
                            prefixIcon: const AppIcon(AppIcons.barcode),
                            labelText: tr('scan_field'),
                            isDense: true,
                          ),
                          onEditingComplete:
                              () {}, // ما نفقدش الـ Focus بعد Enter
                          onSubmitted: (v) {
                            _scan.clear();
                            unawaited(_onScan(v));
                          },
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _actions() => Row(
    children: [
      IconButton.outlined(
        tooltip: tr('prev'),
        onPressed: () => _step(-1),
        icon: const AppIcon(AppIcons.caretLeft),
      ),
      const SizedBox(width: 6),
      IconButton.outlined(
        tooltip: tr('next'),
        onPressed: () => _step(1),
        icon: const AppIcon(AppIcons.caretRight),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: OutlinedButton.icon(
          onPressed: _lookup,
          icon: const AppIcon(AppIcons.search, size: 18),
          label: Text(tr('lookup')),
        ),
      ),
    ],
  );

  Widget _palletContentsStrip() {
    final chips = _palletContents
        .map(
          (row) => Container(
            margin: const EdgeInsetsDirectional.only(end: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: orange.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ltrText(
              '${row['item']} × ${row['qty']}',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        )
        .toList();
    return SizedBox(
      height: 34,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(8),
        ),
        child: _palletContentsError
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  tr('pallet_summary_unavailable'),
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            : _palletContents.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  tr('pallet_contents_empty'),
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(children: chips),
              ),
      ),
    );
  }

  Widget _idle() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(
          _lines.isNotEmpty && _pending.isEmpty
              ? AppIcons.checkCircle
              : AppIcons.barcode,
          size: 88,
          color: _lines.isNotEmpty && _pending.isEmpty
              ? okGreen
              : Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          _lines.isNotEmpty && _pending.isEmpty
              ? tr('all_done')
              : tr('scan_prompt'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );

  Widget _chip(String t, Color bg, Color fg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      t,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
    ),
  );

  Widget _card(Line l) {
    return SingleChildScrollView(
      child: GlassCard(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('sku'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
            ltrText(
              l.item,
              align: TextAlign.center,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            ltrText(
              l.description.isEmpty ? '—' : l.description,
              align: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                _chip(
                  tr(l.hasPick ? 'pick_closed' : 'pick_open'),
                  l.hasPick ? okGreenPale : warnYellowPale,
                  l.hasPick ? okGreen : Theme.of(context).colorScheme.onSurface,
                ),
                if (l.barcodes.isNotEmpty)
                  Container(
                    constraints: const BoxConstraints(maxWidth: 250),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Directionality(
                      textDirection: Lang.i.dir,
                      child: Text(
                        '${tr('barcode_label')}: ${l.barcodes.take(2).join(' · ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (l.imageUrl.isNotEmpty) ...[
              const SizedBox(height: 8),
              Center(
                child: SizedBox(
                  height: 120,
                  child: Image.network(
                    l.imageUrl,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    width: double.infinity,
                    cacheHeight: 480,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return const Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      );
                    },
                    errorBuilder: (context, error, stackTrace) => SizedBox(
                      height: 72,
                      child: Center(
                        child: Text(
                          tr('image_unavailable'),
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                if (l.counted > 0)
                  _chip(
                    tr('counted_earlier', {'n': l.counted}),
                    okGreenPale,
                    okGreen,
                  ),
                if (l.notFound > 0)
                  _chip(
                    tr('nf_chip', {'n': l.notFound}),
                    warnYellowPale,
                    Theme.of(context).colorScheme.onSurface,
                  ),
                if (l.damage > 0)
                  _chip(tr('dmg_chip', {'n': l.damage}), badRedPale, badRed),
              ],
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: _toggleCumulativeScan,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    AppIcon(
                      _cumulativeScan ? AppIcons.checkSquare : AppIcons.square,
                      size: 20,
                      color: _cumulativeScan
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tr('scan_plus_one'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _quantitySelector(),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton(
                      key: const ValueKey('confirm_count_action'),
                      onPressed: _busy ? null : _confirm,
                      child: _busy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              tr('confirm_qty'),
                              style: const TextStyle(fontSize: 16),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: tr('undo'),
                  child: OutlinedButton.icon(
                    onPressed:
                        _busy ||
                            (l.counted <= 0 && l.damage <= 0 && l.notFound <= 0)
                        ? null
                        : _undoLastCount,
                    icon: const AppIcon(AppIcons.undo, size: 17),
                    label: Text(tr('undo_short')),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(76, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortageAllocation {
  final int notFound;
  final int damage;
  final String reason;
  final Uint8List? photo;

  const _ShortageAllocation({
    required this.notFound,
    required this.damage,
    required this.reason,
    required this.photo,
  });
}

/// نافذة الناقص: المتوقع / المعدود / الناقص، وتقسيمه بين NOT FOUND و DAMAGE.
class _ShortageSheet extends StatefulWidget {
  const _ShortageSheet();

  @override
  State<_ShortageSheet> createState() => _ShortageSheetState();
}

class _ShortageSheetState extends State<_ShortageSheet> {
  final _dm = TextEditingController(text: '0');
  final _reason = TextEditingController();
  Uint8List? _photo;
  bool _photoBusy = false;
  String? _photoError;

  int get _dmV => int.tryParse(_dm.text) ?? 0;

  @override
  void dispose() {
    _dm.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDamagePhoto() async {
    setState(() {
      _photoBusy = true;
      _photoError = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null || !mounted) return;
      final raw = await file.readAsBytes();
      if (raw.length > 20000000) {
        setState(() => _photoError = 'damage_photo_too_large');
        return;
      }
      final compressed = await compute(_compressDamagePhoto, raw);
      if (!mounted) return;
      if (compressed == null) {
        setState(() => _photoError = 'damage_photo_invalid');
        return;
      }
      setState(() => _photo = compressed);
    } catch (_) {
      if (mounted) setState(() => _photoError = 'damage_photo_invalid');
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Widget _row(String label, TextEditingController c) => Row(
    children: [
      Expanded(
        flex: 3,
        child: Text(
          label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ),
      Expanded(
        flex: 2,
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          onChanged: (_) => setState(() {}),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('shortage_title'),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(tr('shortage_damage_hint')),
            const SizedBox(height: 14),
            _row(tr('damage'), _dm),
            if (_dmV > 0) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _reason,
                maxLines: 2,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: tr('damage_reason'),
                  hintText: tr('damage_reason_hint'),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: _photoBusy ? null : _pickDamagePhoto,
                icon: _photoBusy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const AppIcon(AppIcons.cameraPlus),
                label: Text(
                  _photo == null
                      ? tr('damage_photo_add')
                      : tr('damage_photo_selected'),
                ),
              ),
              if (_photo != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Image.memory(_photo!, height: 96, fit: BoxFit.contain),
                ),
              if (_photoError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    tr(_photoError!),
                    style: const TextStyle(color: badRed),
                  ),
                ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('back_edit')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed:
                        (_dmV == 0 || _reason.text.trim().isNotEmpty) &&
                            !_photoBusy
                        ? () => Navigator.pop(
                            context,
                            _ShortageAllocation(
                              notFound: 0,
                              damage: _dmV,
                              reason: _reason.text.trim(),
                              photo: _photo,
                            ),
                          )
                        : null,
                    child: Text(tr('confirm')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
