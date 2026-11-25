import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// الألوان والتنسيق مأخوذة من صفحة dc-toolbox المرجعية:
// الكريمي للخلفيات، البرتقالي للهيدر والأزرار والتمييز، العنابي للنصوص والأسطح الداكنة، والليموني للتأكيد.
const orange = Color(0xFFFF5900);
const orangeDark = Color(0xFFB34700);
const orangeLight = Color(0xFFFF944D);
const orangePale = Color(0xFFFFD1B3);
const cream = Color(0xFFF4EDE3);
const maroon = Color(0xFF411517); // burgundy في الصفحة المرجعية
const lime = Color(0xFFCFFF00);
const grayText = Color(0xFF595959);
const okGreen = Color(0xFF1A9E52);
const okGreenPale = Color(0xFFD4F5E2);
const badRed = Color(0xFFC0392B);
const badRedPale = Color(0xFFFDE8E6);
const warnYellow = Color(0xFFF39C12);
const warnYellowPale = Color(0xFFFEF3D7);
const cardWhite = Colors.white;
const darkBackground = Color(0xFF151719);
const darkSurface = Color(0xFF23272A);
const darkSurfaceRaised = Color(0xFF2C3135);
const darkText = Color(0xFFF4EDE3);
const darkMutedText = Color(0xFFB8B8B8);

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

/// إطار البطاقات: برتقالي خفيف 10%.
final cardBorder = orange.withValues(alpha: 0.10);

ThemeData buildTheme({bool dark = false}) {
  final foreground = dark ? darkText : maroon;
  final surface = dark ? darkSurface : cardWhite;
  final background = dark ? darkBackground : cream;
  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: dark ? orangeLight : orangeDark,
    onPrimary: Colors.white,
    secondary: dark ? orangeLight : orangeDark,
    onSecondary: dark ? darkBackground : Colors.white,
    error: badRed,
    onError: Colors.white,
    surface: surface,
    onSurface: foreground,
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: orange.withValues(alpha: 0.45), width: 1.5),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: kFont,
    fontFamilyFallback: kFontFallback,
    brightness: dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: background,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? darkSurface : orangeDark,
      foregroundColor: darkText,
      elevation: 4,
      scrolledUnderElevation: 4,
      shadowColor: maroon.withValues(alpha: 0.2),
      surfaceTintColor: Colors.transparent,
      iconTheme: const IconThemeData(color: darkText),
      actionsIconTheme: const IconThemeData(color: darkText),
      titleTextStyle: const TextStyle(
        fontFamily: kFont,
        fontFamilyFallback: kFontFallback,
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: darkText,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 2,
      shadowColor: maroon.withValues(alpha: 0.06),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: orange.withValues(alpha: dark ? 0.2 : 0.1),
          width: 1.5,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: orangeDark,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: dark ? darkSurfaceRaised : cream,
        foregroundColor: foreground,
        side: BorderSide(color: orange.withValues(alpha: 0.55), width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: foreground),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: orangeDark,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? darkSurfaceRaised : cream,
      selectedColor: orange.withValues(alpha: dark ? 0.22 : 0.12),
      labelStyle: TextStyle(
        color: foreground,
        fontWeight: FontWeight.w600,
        fontFamily: kFont,
        fontFamilyFallback: kFontFallback,
      ),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: s.contains(WidgetState.selected)
              ? (dark ? orangeLight : orangeDark)
              : Colors.transparent,
          width: 1.5,
        ),
      ),
      checkmarkColor: orange,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? darkSurfaceRaised : cream,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: orangeLight, width: 2),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: orangeDark,
      linearTrackColor: orange.withValues(alpha: 0.22),
      linearMinHeight: 6,
    ),
    dividerTheme: DividerThemeData(
      color: dark
          ? darkMutedText.withValues(alpha: 0.25)
          : orange.withValues(alpha: 0.12),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? darkSurface : cream,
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
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Colors.white
            : orange.withValues(alpha: 0.6),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? orangeDark
            : orange.withValues(alpha: 0.25),
      ),
    ),
  );
}

/// شعار صغير: مربع مائل بحرف، ونص الاسم باللون الكريمي مع كلمة بالليموني (زي topbar-logo في الصفحة المرجعية).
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
    final box = onLight ? orangeDark : cream;
    final letter = onLight ? cream : orangeDark;
    final main = onLight ? darkText : cream;
    final acc = onLight ? orangeDark : lime;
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
