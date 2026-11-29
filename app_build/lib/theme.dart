import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const primaryBlue = Color(0xFF0EA5E9);
const skyBlue = Color(0xFF38BDF8);
const orange = skyBlue;
const orangeDark = primaryBlue;
const orangeLight = Color(0xFF7DD3FC);
const orangePale = Color(0xFFE0F2FE);
const cream = Color(0xFFF5F7FA);
const maroon = Color(0xFF0F172A);
const lime = Color(0xFFD1FAE5);
const grayText = Color(0xFF64748B);
const okGreen = Color(0xFF16A36A);
const okGreenPale = Color(0xFFDCFCE7);
const badRed = Color(0xFFE11D48);
const badRedPale = Color(0xFFFFE4E6);
const warnYellow = Color(0xFFFFF1F2);
const warnYellowPale = Color(0xFFFFF1F2);
const cardWhite = Colors.white;
const darkBackground = Color(0xFF0B1220);
const darkSurface = Color(0xFF111C2E);
const darkSurfaceRaised = Color(0xFF17243A);
const darkText = Color(0xFFE2E8F0);
const darkMutedText = Color(0xFF94A3B8);

class AppAppearance extends ChangeNotifier {
  AppAppearance._();
  static final AppAppearance i = AppAppearance._();

  bool darkMode = false;
  ThemeMode get themeMode => darkMode ? ThemeMode.dark : ThemeMode.light;

  Future<void> load() async {
    final preferences = await SharedPreferences.getInstance();
    darkMode = preferences.getBool('dark_mode') ?? false;
    notifyListeners();
  }

  Future<void> toggleDarkMode(bool enabled) async {
    darkMode = enabled;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool('dark_mode', enabled);
  }
}

/// خط Poppins للأرقام والحروف اللاتينية، وCairo للعربية (Poppins مفيهوش حروف عربية).
const kFont = 'Poppins';
const kFontFallback = ['Cairo'];

/// الأرقام والأكواد اللاتينية تفضل من اليسار لليمين حتى في الواجهة العربية.
Widget ltrText(String s, {TextStyle? style, TextAlign? align}) =>
    Text(s, textDirection: TextDirection.ltr, style: style, textAlign: align);

final cardBorder = primaryBlue.withValues(alpha: 0.12);

ThemeData buildTheme({bool dark = false}) {
  final foreground = dark ? darkText : maroon;
  final surface = dark ? darkSurface : cardWhite;
  final background = dark ? darkBackground : cream;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: primaryBlue,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: dark ? orangeLight : primaryBlue,
        onPrimary: dark ? darkBackground : Colors.white,
        secondary: dark ? skyBlue : primaryBlue,
        onSecondary: dark ? darkBackground : Colors.white,
        error: badRed,
        onError: Colors.white,
        surface: surface,
        onSurface: foreground,
        surfaceContainerHighest: dark
            ? darkSurfaceRaised
            : const Color(0xFFEAF0F6),
      );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(
      color: primaryBlue.withValues(alpha: 0.18),
      width: 1,
    ),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: kFont,
    fontFamilyFallback: kFontFallback,
    brightness: dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: background,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? darkSurface : Colors.white,
      foregroundColor: foreground,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      iconTheme: IconThemeData(color: dark ? skyBlue : primaryBlue),
      actionsIconTheme: IconThemeData(color: dark ? skyBlue : primaryBlue),
      titleTextStyle: TextStyle(
        fontFamily: kFont,
        fontFamilyFallback: kFontFallback,
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: dark ? darkText : maroon,
      ),
      shape: Border(
        bottom: BorderSide(
          color: primaryBlue.withValues(alpha: dark ? 0.12 : 0.08),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface.withValues(alpha: dark ? 0.86 : 0.9),
      elevation: 0,
      shadowColor: const Color(0xFF0F172A).withValues(alpha: 0.06),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: primaryBlue.withValues(alpha: dark ? 0.18 : 0.1),
          width: 1,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: dark ? skyBlue : primaryBlue,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: dark ? darkSurfaceRaised : Colors.white,
        foregroundColor: foreground,
        side: BorderSide(color: primaryBlue.withValues(alpha: 0.25)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: foreground),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: dark ? skyBlue : primaryBlue,
      foregroundColor: dark ? darkBackground : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? darkSurfaceRaised : Colors.white,
      selectedColor: primaryBlue.withValues(alpha: dark ? 0.24 : 0.12),
      labelStyle: TextStyle(
        color: foreground,
        fontWeight: FontWeight.w600,
        fontFamily: kFont,
        fontFamilyFallback: kFontFallback,
      ),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: s.contains(WidgetState.selected)
              ? (dark ? orangeLight : primaryBlue)
              : Colors.transparent,
          width: 1.5,
        ),
      ),
      checkmarkColor: primaryBlue,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? darkSurfaceRaised : Colors.white,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: primaryBlue, width: 1.5),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: dark ? skyBlue : primaryBlue,
      linearTrackColor: primaryBlue.withValues(alpha: 0.15),
      linearMinHeight: 6,
    ),
    dividerTheme: DividerThemeData(
      color: dark
          ? darkMutedText.withValues(alpha: 0.25)
          : primaryBlue.withValues(alpha: 0.1),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? darkSurface : Colors.white,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? darkSurfaceRaised : maroon,
      contentTextStyle: const TextStyle(
        color: darkText,
        fontFamily: kFont,
        fontFamilyFallback: kFontFallback,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? darkSurface : Colors.white,
      indicatorColor: primaryBlue.withValues(alpha: 0.14),
      elevation: 0,
      height: 72,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected)
              ? (dark ? skyBlue : primaryBlue)
              : grayText,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Colors.white
            : primaryBlue.withValues(alpha: 0.5),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? primaryBlue
            : primaryBlue.withValues(alpha: 0.22),
      ),
    ),
  );
}

/// شعار صغير: مربع أزرق بحرف، ونص الاسم مع كلمة مميزة بالأخضر.
class BrandMark extends StatelessWidget {
  final String text; // مثال: 'Order'
  final String accent; // مثال: 'Checker'
  final bool onLight; // true لما يكون فوق خلفية كريمية (صفحة الدخول)
  const BrandMark({
    super.key,
    required this.text,
    required this.accent,
    this.onLight = false,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final box = primaryBlue;
    final letter = Colors.white;
    final main = dark ? darkText : maroon;
    final acc = onLight ? primaryBlue : okGreen;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.rotate(
          angle: 4.7 * math.pi / 180,
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: box,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Q',
              style: TextStyle(
                color: letter,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                height: 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          text,
          style: TextStyle(
            color: main,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          accent,
          style: TextStyle(
            color: acc,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
