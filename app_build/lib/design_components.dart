import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'strings.dart';
import 'theme.dart';

// Draw the package's Duotone font directly to stay compatible with current Flutter IconData.
class AppIconData {
  const AppIconData(this.primary, this.secondary);

  final IconData primary;
  final IconData secondary;
}

const _phosphorDuotone = 'PhosphorDuotone';
const _phosphorPackage = 'phosphor_flutter';

class AppIcons {
  static const sunDim = AppIconData(
    IconData(
      0xe475,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe474,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const moonStars = AppIconData(
    IconData(
      0xe58f,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe58e,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const translate = AppIconData(
    IconData(
      0xe4a3,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4a2,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const database = AppIconData(
    IconData(
      0xe1df,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe1de,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const cloudCheck = AppIconData(
    IconData(
      0xe1b1,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe1b0,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const usersThree = AppIconData(
    IconData(
      0xe68f,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe68e,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const userGear = AppIconData(
    IconData(
      0xe4cd,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4cc,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const chartLineUp = AppIconData(
    IconData(
      0xe157,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe156,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const gauge = AppIconData(
    IconData(
      0xe629,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe628,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const refresh = AppIconData(
    IconData(
      0xe037,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe036,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const logout = AppIconData(
    IconData(
      0xe42b,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe42a,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const search = AppIconData(
    IconData(
      0xe30d,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe30c,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const storefront = AppIconData(
    IconData(
      0xe471,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe470,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const clear = AppIconData(
    IconData(
      0xec55,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xec54,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const backspace = AppIconData(
    IconData(
      0xe0af,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe0ae,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const minus = AppIconData(
    IconData(
      0xe32b,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe32a,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const add = AppIconData(
    IconData(
      0xe3d5,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe3d4,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const calculator = AppIconData(
    IconData(
      0xe539,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe538,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const print = AppIconData(
    IconData(
      0xe3dd,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe3dc,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const table = AppIconData(
    IconData(
      0xe477,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe476,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const filePdf = AppIconData(
    IconData(
      0xe703,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe702,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const image = AppIconData(
    IconData(
      0xe2cb,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe2ca,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const notes = AppIconData(
    IconData(
      0xe349,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe348,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const open = AppIconData(
    IconData(
      0xe5df,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe5de,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const inventory = AppIconData(
    IconData(
      0xe391,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe390,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const pallet = inventory;
  static const undo = AppIconData(
    IconData(
      0xe039,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe038,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const barcode = AppIconData(
    IconData(
      0xe0b9,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe0b8,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const caretLeft = AppIconData(
    IconData(
      0xe139,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe138,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const caretRight = AppIconData(
    IconData(
      0xe13b,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe13a,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const checkCircle = AppIconData(
    IconData(
      0xe185,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe184,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const checkSquare = AppIconData(
    IconData(
      0xe187,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe186,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const square = AppIconData(
    IconData(
      0xe45f,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe45e,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const cameraPlus = AppIconData(
    IconData(
      0xec59,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xec58,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const upload = AppIconData(
    IconData(
      0xe4c1,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4c0,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const download = AppIconData(
    IconData(
      0xe20d,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe20c,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const history = AppIconData(
    IconData(
      0xe1a1,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe1a0,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const calendar = AppIconData(
    IconData(
      0xe10b,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe10a,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const list = AppIconData(
    IconData(
      0xe2f3,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe2f2,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const truck = AppIconData(
    IconData(
      0xe4b5,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4b4,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const timer = AppIconData(
    IconData(
      0xe493,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe492,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const filter = AppIconData(
    IconData(
      0xe267,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe266,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const userPlus = AppIconData(
    IconData(
      0xe4d1,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4d0,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const wifi = AppIconData(
    IconData(
      0xe4eb,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4ea,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const wifiSlash = AppIconData(
    IconData(
      0xe4f3,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4f2,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const warning = AppIconData(
    IconData(
      0xe4e3,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4e2,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
  static const close = AppIconData(
    IconData(
      0xe4f7,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
    IconData(
      0xe4f6,
      fontFamily: _phosphorDuotone,
      fontPackage: _phosphorPackage,
      matchTextDirection: true,
    ),
  );
}

class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size = 20,
    this.color,
    this.secondaryColor,
    this.semanticLabel,
  });

  final AppIconData icon;
  final double size;
  final Color? color;
  final Color? secondaryColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final primary = color ?? Theme.of(context).colorScheme.primary;
    final secondary = secondaryColor ?? primary;
    return Stack(
      alignment: Alignment.center,
      children: [
        Icon(
          icon.secondary,
          size: size,
          color: secondary.withValues(alpha: 0.2),
        ),
        Icon(
          icon.primary,
          size: size,
          color: primary,
          semanticLabel: semanticLabel,
        ),
      ],
    );
  }
}

class AppIconTile extends StatelessWidget {
  const AppIconTile({
    super.key,
    required this.icon,
    this.selected = false,
    this.size = 38,
    this.iconSize = 21,
    this.color,
  });

  final AppIconData icon;
  final bool selected;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final primary = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: primary.withValues(alpha: selected ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: AppIcon(icon, size: iconSize, color: primary),
    );
  }
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.padding,
    this.onTap,
    this.borderRadius = 18,
    this.blur = 6,
  });

  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final double borderRadius;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    final surface = dark
        ? darkSurface.withValues(alpha: 0.88)
        : Colors.white.withValues(alpha: 0.84);
    return Padding(
      padding: margin,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A).withValues(alpha: 0.05),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: radius,
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary
                      .withValues(alpha: dark ? 0.18 : 0.1),
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: onTap == null
                    ? Padding(padding: padding ?? EdgeInsets.zero, child: child)
                    : InkWell(
                        onTap: onTap,
                        borderRadius: radius,
                        child: Padding(
                          padding: padding ?? EdgeInsets.zero,
                          child: child,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum AppDestination { orders, data, users, kpi }

class AppNavigationFrame extends StatelessWidget {
  const AppNavigationFrame({
    super.key,
    required this.selected,
    required this.child,
  });

  final AppDestination selected;
  final Widget child;

  List<AppDestination> get _destinations => [
    AppDestination.orders,
    if (Api.i.isAdmin) ...[
      AppDestination.data,
      AppDestination.users,
      AppDestination.kpi,
    ],
  ];

  String _label(AppDestination destination) => switch (destination) {
    AppDestination.orders => tr('orders_nav'),
    AppDestination.data => tr('data'),
    AppDestination.users => tr('users'),
    AppDestination.kpi => tr('reviewer_kpi'),
  };

  AppIconData _icon(AppDestination destination) => switch (destination) {
    AppDestination.orders => AppIcons.inventory,
    AppDestination.data => AppIcons.database,
    AppDestination.users => AppIcons.usersThree,
    AppDestination.kpi => AppIcons.chartLineUp,
  };

  void _navigate(BuildContext context, AppDestination destination) {
    if (destination == selected) return;
    final route = switch (destination) {
      AppDestination.orders => '/orders',
      AppDestination.data => '/data',
      AppDestination.users => '/users',
      AppDestination.kpi => '/kpi',
    };
    Navigator.of(context).pushReplacementNamed(route);
  }

  @override
  Widget build(BuildContext context) {
    final destinations = _destinations;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return Scaffold(
            body: SafeArea(
              child: Row(
                textDirection: Directionality.of(context),
                children: [
                  _Sidebar(
                    key: const ValueKey('app_sidebar'),
                    destinations: destinations,
                    selected: selected,
                    label: _label,
                    icon: _icon,
                    onSelected: (destination) =>
                        _navigate(context, destination),
                  ),
                  Expanded(child: child),
                ],
              ),
            ),
          );
        }

        return Scaffold(
          body: child,
          bottomNavigationBar: destinations.length < 2
              ? null
              : NavigationBar(
                  selectedIndex: destinations.indexOf(selected),
                  onDestinationSelected: (index) =>
                      _navigate(context, destinations[index]),
                  destinations: [
                    for (final destination in destinations)
                      NavigationDestination(
                        icon: AppIconTile(
                          icon: _icon(destination),
                          iconSize: 22,
                          size: 38,
                        ),
                        selectedIcon: AppIconTile(
                          icon: _icon(destination),
                          selected: true,
                          iconSize: 22,
                          size: 38,
                        ),
                        label: _label(destination),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    super.key,
    required this.destinations,
    required this.selected,
    required this.label,
    required this.icon,
    required this.onSelected,
  });

  final List<AppDestination> destinations;
  final AppDestination selected;
  final String Function(AppDestination) label;
  final AppIconData Function(AppDestination) icon;
  final ValueChanged<AppDestination> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    width: 92,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: BorderDirectional(end: BorderSide(color: cardBorder)),
    ),
    child: Column(
      children: [
        const SizedBox(height: 14),
        Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primaryBlue,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'Q',
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 20),
        for (final destination in destinations)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Tooltip(
              message: label(destination),
              child: InkWell(
                onTap: () => onSelected(destination),
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 76,
                  child: Column(
                    children: [
                      AppIconTile(
                        icon: icon(destination),
                        selected: destination == selected,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label(destination),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: destination == selected
                              ? Theme.of(context).colorScheme.primary
                              : grayText,
                          fontSize: 10,
                          fontWeight: destination == selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const Spacer(),
        IconButton(
          tooltip: tr('dark_mode'),
          onPressed: () =>
              AppAppearance.i.toggleDarkMode(!AppAppearance.i.darkMode),
          icon: AppIcon(
            AppAppearance.i.darkMode ? AppIcons.sunDim : AppIcons.moonStars,
          ),
        ),
        IconButton(
          tooltip: tr('language'),
          onPressed: Lang.i.toggle,
          icon: const AppIcon(AppIcons.translate),
        ),
        const SizedBox(height: 10),
      ],
    ),
  );
}
