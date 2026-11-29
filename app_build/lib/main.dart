import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api.dart';
import 'card_page.dart';
import 'config.dart';
import 'design_components.dart';
import 'strings.dart';
import 'theme.dart';
import 'data_page.dart';
import 'kpi_page.dart';
import 'users_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Lang.i.load();
  await AppAppearance.i.load();
  await Supabase.initialize(
    url: supabaseUrl,
    publishableKey: supabasePublishableKey,
  );
  await Api.i.initializeOfflineQueue();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppAppearance.i,
      builder: (context, _) => ListenableBuilder(
        listenable: Lang.i,
        builder: (context, _) => MaterialApp(
          title: tr('app_title'),
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          darkTheme: buildTheme(dark: true),
          themeMode: AppAppearance.i.themeMode,
          routes: {
            '/orders': (_) => const OrdersPage(),
            '/data': (_) => const DataPage(),
            '/users': (_) => const UsersPage(),
            '/kpi': (_) => const KpiPage(),
          },
          builder: (c, w) =>
              Directionality(textDirection: Lang.i.dir, child: w!),
          home: const Splash(),
        ),
      ),
    );
  }
}

class Splash extends StatelessWidget {
  const Splash({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: Api.i.tryAutoLogin(),
      builder: (c, s) {
        if (!s.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return s.data! ? const OrdersPage() : const LoginPage();
      },
    );
  }
}

// ---------------- تسجيل الدخول ----------------
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _pin = TextEditingController();
  String? _errKey;
  bool _busy = false;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _errKey = null;
    });
    try {
      final ok = await Api.i.login(_pin.text.trim());
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const OrdersPage()),
        );
        return;
      }
      setState(() => _errKey = 'err_pin');
    } catch (e) {
      if (kDebugMode) debugPrint('Login RPC failed: $e');
      setState(
        () => _errKey = e.toString().contains('too_many_attempts')
            ? 'err_rate_limit'
            : 'err_conn',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Lang.i,
      builder: (context, _) => Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: const LangButton(light: false),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: GlassCard(
                    margin: const EdgeInsets.all(24),
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FittedBox(
                          child: BrandMark(
                            text: tr('brand_a'),
                            accent: tr('brand_b'),
                            onLight: true,
                          ),
                        ),
                        const SizedBox(height: 28),
                        TextField(
                          controller: _pin,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: tr('pin_label'),
                            errorText: _errKey == null ? null : tr(_errKey!),
                          ),
                          onSubmitted: (_) => _go(),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                            onPressed: _busy ? null : _go,
                            child: Text(tr('login_btn')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- قائمة الطلبات (الشاشة الرئيسية) ----------------
class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> with WidgetsBindingObserver {
  static const int _ordersPageSize = 100;

  List<OrderSummary> _orders = [];
  bool _loading = true;
  bool _error = false;
  bool _loadingMore = false;
  bool _loadMoreError = false;
  bool _hasMore = true;
  bool _isForeground = true;
  bool _refreshing = false;
  bool _searchExpanded = false;
  OrderCursor? _cursor;
  Widget? _splitCard;
  int _loadGeneration = 0;
  String _status = 'open'; // open | all
  final _search = TextEditingController();
  Timer? _debounce;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _auto = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_isOrdersPageVisible) {
        _load(silent: true, refreshOnly: true);
      }
    });
  }

  bool get _isOrdersPageVisible =>
      mounted &&
      _isForeground &&
      !_loading &&
      !_loadingMore &&
      !_refreshing &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground && _isOrdersPageVisible) {
      _load(silent: true, refreshOnly: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _auto?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({
    bool silent = false,
    bool append = false,
    bool refreshOnly = false,
  }) async {
    if (append && (_loadingMore || !_hasMore || _loading || _refreshing)) {
      return;
    }
    if (refreshOnly && (_loading || _loadingMore || _refreshing)) return;
    final generation = append ? _loadGeneration : ++_loadGeneration;
    if (append) {
      setState(() {
        _loadingMore = true;
        _loadMoreError = false;
      });
    } else if (refreshOnly) {
      _refreshing = true;
    } else {
      _loadingMore = false;
      _loadMoreError = false;
    }
    if (!silent && !append) {
      setState(() {
        _loading = true;
        _error = false;
      });
    }
    try {
      final page = await Api.i.orders(
        status: _status,
        search: _search.text.trim(),
        cursor: append ? _cursor : null,
        limit: _ordersPageSize,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (append) {
          final existingIds = _orders.map((order) => order.workId).toSet();
          _orders.addAll(
            page.orders.where((order) => existingIds.add(order.workId)),
          );
        } else if (refreshOnly) {
          final refreshedIds = page.orders.map((order) => order.workId).toSet();
          _orders = [
            ...page.orders,
            ..._orders.where((order) => !refreshedIds.contains(order.workId)),
          ];
        } else {
          _orders = page.orders;
        }
        _cursor = append || refreshOnly
            ? (_orders.isEmpty ? null : OrderCursor.after(_orders.last))
            : page.nextCursor;
        _hasMore = append
            ? page.hasMore
            : refreshOnly
            ? page.hasMore || (_hasMore && _orders.length > _ordersPageSize)
            : page.hasMore;
        _error = false;
        _loadMoreError = false;
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          if (append) {
            _loadMoreError = true;
          } else if (!silent) {
            _error = true;
          }
        });
      }
    } finally {
      if (refreshOnly) _refreshing = false;
      if (mounted && generation == _loadGeneration) {
        setState(() {
          if (append) {
            _loadingMore = false;
          } else if (!silent) {
            _loading = false;
          }
        });
      }
    }
  }

  Future<void> _loadMore() => _load(append: true);

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _open(OrderSummary o) async {
    if (o.approvedAt != null) {
      _toast(tr('approved_by', {'name': o.approvedByName ?? ''}));
      return;
    }
    if (o.lockedByOther) {
      _toast(tr('order_locked', {'name': o.lockedByName}));
      return;
    }
    try {
      final r = await Api.i.openOrder(o.workId);
      if (!mounted) return;
      if (r['status'] == 'locked') {
        _toast(tr('order_locked', {'name': r['locked_by'] ?? ''}));
        _load(silent: true);
        return;
      }
      if (r['status'] == 'approved') {
        _toast(tr('approved_already'));
        _load(silent: true);
        return;
      }
      if (r['status'] != 'ok') {
        _toast(tr('open_err'));
        return;
      }
      if (MediaQuery.sizeOf(context).width >= 1280) {
        setState(() {
          _splitCard = CardPage(
            key: ValueKey(o.workId),
            order: o,
            palletNo: r['pallet_no'] as String,
            onClose: () {
              if (!mounted) return;
              setState(() => _splitCard = null);
              _load(silent: true, refreshOnly: true);
            },
          );
        });
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              CardPage(order: o, palletNo: r['pallet_no'] as String),
        ),
      );
      if (mounted) _load(silent: true);
    } catch (_) {
      if (mounted) _toast(tr('open_err'));
    }
  }

  Future<void> _unlock(OrderSummary o) async {
    if (!Api.i.isAdmin || !o.lockedByOther) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: Lang.i.dir,
        child: AlertDialog(
          title: Text(tr('unlock')),
          content: Text(tr('in_review_by', {'name': o.lockedByName})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('unlock')),
            ),
          ],
        ),
      ),
    );
    if (yes != true) return;
    try {
      await Api.i.forceUnlock(o.workId);
      _toast(tr('unlocked'));
      _load(silent: true);
    } catch (_) {
      _toast(tr('err_generic'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Lang.i,
      builder: (context, _) => AppNavigationFrame(
        selected: AppDestination.orders,
        child: Scaffold(
          appBar: AppBar(
            toolbarHeight: 64,
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BrandMark(text: tr('brand_a'), accent: tr('brand_b')),
                  Text(
                    tr('welcome', {'name': Api.i.name ?? ''}),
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
                onPressed: _load,
                icon: const AppIcon(AppIcons.refresh),
              ),
              IconButton(
                tooltip: tr('logout'),
                onPressed: () async {
                  await Api.i.logout();
                  if (!context.mounted) return;
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(builder: (_) => const LoginPage()),
                  );
                },
                icon: const AppIcon(AppIcons.logout),
              ),
            ],
          ),
          drawer: Drawer(
            child: SafeArea(
              child: Column(
                children: [
                  DrawerHeader(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          BrandMark(text: tr('brand_a'), accent: tr('brand_b')),
                          const SizedBox(height: 8),
                          Text(tr('welcome', {'name': Api.i.name ?? ''})),
                        ],
                      ),
                    ),
                  ),
                  SwitchListTile(
                    secondary: AppIconTile(
                      icon: AppAppearance.i.darkMode
                          ? AppIcons.sunDim
                          : AppIcons.moonStars,
                    ),
                    title: Text(tr('dark_mode')),
                    subtitle: Text(tr('dark_mode_hint')),
                    value: AppAppearance.i.darkMode,
                    onChanged: AppAppearance.i.toggleDarkMode,
                  ),
                  ListTile(
                    leading: const AppIconTile(icon: AppIcons.translate),
                    title: Text(tr('language')),
                    trailing: Text(tr('lang_toggle')),
                    onTap: () {
                      Navigator.pop(context);
                      Lang.i.toggle();
                    },
                  ),
                  if (Api.i.isAdmin) const Divider(),
                  if (Api.i.isAdmin)
                    ListTile(
                      leading: const AppIconTile(icon: AppIcons.database),
                      title: Text(tr('data')),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context).pushReplacementNamed('/data');
                      },
                    ),
                  if (Api.i.isAdmin)
                    ListTile(
                      leading: const AppIconTile(icon: AppIcons.userGear),
                      title: Text(tr('users')),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context).pushReplacementNamed('/users');
                      },
                    ),
                  if (Api.i.isAdmin)
                    ListTile(
                      leading: const AppIconTile(icon: AppIcons.chartLineUp),
                      title: Text(tr('reviewer_kpi')),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.of(context).pushReplacementNamed('/kpi');
                      },
                    ),
                  const Spacer(),
                  const Divider(),
                  ListTile(
                    leading: const AppIconTile(icon: AppIcons.logout),
                    title: Text(tr('logout')),
                    onTap: () async {
                      Navigator.pop(context);
                      await Api.i.logout();
                      if (!context.mounted) return;
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(builder: (_) => const LoginPage()),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final showSplit =
                  _splitCard != null && constraints.maxWidth >= 1000;
              if (_splitCard != null && !showSplit) return _splitCard!;
              if (!showSplit) return _ordersList();
              return Row(
                textDirection: Directionality.of(context),
                children: [
                  Expanded(flex: 5, child: _ordersList()),
                  VerticalDivider(
                    width: 1,
                    color: primaryBlue.withValues(alpha: 0.12),
                  ),
                  Expanded(
                    flex: 6,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: _splitCard!,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _ordersList() => Column(
    children: [
      GlassCard(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final filter in const [
                        ['open', 'f_open'],
                        ['all', 'f_all_orders'],
                      ])
                        ChoiceChip(
                          label: Text(tr(filter[1])),
                          selected: _status == filter[0],
                          onSelected: (_) {
                            setState(() => _status = filter[0]);
                            _load();
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: tr('orders_search'),
                  onPressed: () {
                    final hide = _searchExpanded;
                    setState(() => _searchExpanded = !hide);
                    if (hide && _search.text.isNotEmpty) {
                      _search.clear();
                      _load();
                    }
                  },
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: primaryBlue.withValues(alpha: 0.1),
                    foregroundColor: primaryBlue,
                    shape: const CircleBorder(),
                  ),
                  icon: const AppIcon(AppIcons.search),
                ),
              ],
            ),
            if (_searchExpanded) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const AppIcon(AppIcons.search),
                  hintText: tr('orders_search'),
                  isDense: true,
                ),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 350), _load);
                },
              ),
            ],
          ],
        ),
      ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error
            ? Center(child: Text(tr('orders_err')))
            : _orders.isEmpty
            ? Center(child: Text(tr('no_orders')))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.only(top: 6, bottom: 24),
                  itemCount:
                      _orders.length +
                      (_hasMore || _loadingMore || _loadMoreError ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index < _orders.length) {
                      return _OrderCard(
                        order: _orders[index],
                        onTap: () => _open(_orders[index]),
                        onLongPress: () => _unlock(_orders[index]),
                      );
                    }
                    if (_loadingMore) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return Center(
                      child: TextButton(
                        onPressed: _loadMore,
                        child: Text(tr(_loadMoreError ? 'retry' : 'load_more')),
                      ),
                    );
                  },
                ),
              ),
      ),
    ],
  );
}

class _OrderCard extends StatelessWidget {
  final OrderSummary order;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _OrderCard({
    required this.order,
    required this.onTap,
    required this.onLongPress,
  });

  Widget _pill(BuildContext context, String t, {Color? bg, Color? fg}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: bg ?? orange.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          t,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fg ?? Theme.of(context).colorScheme.onSurface,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final o = order;
    final locked = o.lockedByOther;
    final theme = Theme.of(context);
    final progressColor = o.missing > 0
        ? badRed
        : o.damage > 0
        ? warnYellow
        : okGreen;
    return Opacity(
      opacity: locked ? 0.6 : 1,
      child: GlassCard(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ltrText(
                        o.orderNo,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                        align: TextAlign.start,
                      ),
                    ),
                    ltrText(
                      '${(o.progress * 100).round()}%',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    AppIcon(
                      AppIcons.storefront,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        o.storeName ?? tr('branch_unknown'),
                        style: TextStyle(
                          color: o.storeName == null
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: o.progress,
                    color: progressColor,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _pill(context, tr('lines_total', {'n': o.total})),
                    _pill(
                      context,
                      tr('reviewed_n', {'n': o.reviewed}),
                      bg: okGreenPale,
                      fg: okGreen,
                    ),
                    _pill(context, tr('left_n', {'n': o.pending})),
                    if (o.shortage > 0)
                      _pill(
                        context,
                        tr('short_badge', {'n': o.shortage}),
                        bg: o.missing > 0 ? badRedPale : warnYellowPale,
                        fg: o.missing > 0 ? badRed : maroon,
                      ),
                    if (o.approvedAt != null)
                      _pill(
                        context,
                        tr('approved_by', {'name': o.approvedByName ?? ''}),
                        bg: okGreenPale,
                        fg: okGreen,
                      ),
                    if (o.lockedByName != null)
                      _pill(
                        context,
                        o.lockedByMe
                            ? tr('yours')
                            : tr('in_review_by', {'name': o.lockedByName}),
                        bg: o.lockedByMe
                            ? orange.withValues(alpha: 0.18)
                            : maroon,
                        fg: o.lockedByMe
                            ? theme.colorScheme.onSurface
                            : darkText,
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
}

// ---------------- مسح الباركود بالكاميرا ----------------
class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('camera_title'))),
      body: MobileScanner(
        onDetect: (capture) {
          if (_done || capture.barcodes.isEmpty) return;
          final v = capture.barcodes.first.rawValue;
          if (v == null) return;
          _done = true;
          Navigator.of(context).pop(v);
        },
      ),
    );
  }
}
