import 'package:flutter/material.dart';

/// The single dark "exhibition hall" theme (spec §1). There is no light mode:
/// depth comes from the surface ladder plus 1px hairlines, never shadows, and
/// amber is the only accent — reserved for actionable and currently-selected
/// elements.

const ColorScheme wallScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFE0A458),
  onPrimary: Color(0xFF17140F),
  primaryContainer: Color(0xFF4A3A22),
  onPrimaryContainer: Color(0xFFE0A458),
  secondary: Color(0xFFA89E91),
  onSecondary: Color(0xFF17140F),
  error: Color(0xFFFF8A80),
  onError: Color(0xFF17140F),
  errorContainer: Color(0xFF4A2420),
  onErrorContainer: Color(0xFFFF8A80),
  surface: Color(0xFF17140F),
  onSurface: Color(0xFFF2ECE1),
  onSurfaceVariant: Color(0xFFA89E91),
  outline: Color(0x29F2ECE1),
  outlineVariant: Color(0x14F2ECE1),
  // Spec §1.1 maps these explicitly. Left unset they all fall back to
  // `surface`, so anything self-styling from the M3 container ladder —
  // StoredImage's broken-image placeholder, menus, bottom sheets — paints
  // page-background-on-page-background and disappears.
  surfaceContainer: Color(0xFF221D17),
  surfaceContainerHigh: Color(0xFF2B251D),
  surfaceContainerHighest: Color(0xFF2B251D),
  surfaceContainerLow: Color(0xFF221D17),
  surfaceContainerLowest: Color(0xFF17140F),
);

/// Tokens from spec §1 that have no `ColorScheme` slot.
abstract final class WallColors {
  /// 面板、清單容器、輸入欄底.
  static const surfaceContainer = Color(0xFF221D17);

  /// 牆磚底、頭像底、內文引用塊.
  static const surfaceContainerHigh = Color(0xFF2B251D);

  /// 長段落內文（比主文字略柔）.
  static const readBody = Color(0xFFDED6C9);

  /// 10px 等寬微標籤、時間戳 — the only grey allowed at 10px.
  static const microGrey = Color(0xFFB5AA9C);

  /// 未選取 chip 的文字色.
  static const chipUnselected = Color(0xFFCFC6B8);

  /// 已核准／已發布徽章文字與容器.
  static const okText = Color(0xFFA6CF8F);
  static const okContainer = Color(0xFF2B3A24);

  /// 待審徽章容器（文字用 primary）.
  static const pendingContainer = Color(0xFF4A3A22);

  /// 髮線：清單分隔 .08 / 面板與欄位邊框 .12 / 次要按鈕邊框 .24.
  static const hairlineList = Color(0x14F2ECE1);
  static const hairlinePanel = Color(0x1FF2ECE1);
  static const hairlineStrong = Color(0x3DF2ECE1);
}

/// Named text styles from spec §1.2.
///
/// No font asset is bundled (and none may be added), so CJK falls through to
/// the platform default and mono styles ask for `'monospace'` with an explicit
/// fallback list. `microLabel` is uppercase by convention — callers uppercase
/// their own Latin text; this style only carries the tracking.
abstract final class WallText {
  /// 32 / 44 w700 — 全螢幕故事標題.
  static const TextStyle storyDisplay = TextStyle(
    fontSize: 32,
    height: 44 / 32,
    fontWeight: FontWeight.w700,
  );

  /// 26 / 38 w700 — 頁面主標.
  static const TextStyle pageTitle = TextStyle(
    fontSize: 26,
    height: 38 / 26,
    fontWeight: FontWeight.w700,
  );

  /// 21 / 30 w700 — 區塊主標.
  static const TextStyle sectionTitle = TextStyle(
    fontSize: 21,
    height: 30 / 21,
    fontWeight: FontWeight.w700,
  );

  /// 19 / 27 w700 — 審核卡標題.
  static const TextStyle cardTitle = TextStyle(
    fontSize: 19,
    height: 27 / 19,
    fontWeight: FontWeight.w700,
  );

  /// 16 / 23 w500 — 牆磚、清單列標題.
  static const TextStyle tileTitle = TextStyle(
    fontSize: 16,
    height: 23 / 16,
    fontWeight: FontWeight.w500,
  );

  /// 17 / 32 w400 — 故事內文.
  static const TextStyle readBody = TextStyle(
    fontSize: 17,
    height: 32 / 17,
    fontWeight: FontWeight.w400,
    color: WallColors.readBody,
  );

  /// 15 / 28 w400 — 表單內文、說明段.
  static const TextStyle body = TextStyle(
    fontSize: 15,
    height: 28 / 15,
    fontWeight: FontWeight.w400,
  );

  /// 12 / 19 w400 — 輔助說明、備註.
  static const TextStyle secondary = TextStyle(
    fontSize: 12,
    height: 19 / 12,
    fontWeight: FontWeight.w400,
    color: Color(0xFFA89E91),
  );

  /// 14 / 1 w500 — 按鈕、chip、分頁.
  static const TextStyle label = TextStyle(
    fontSize: 14,
    height: 1,
    fontWeight: FontWeight.w500,
  );

  /// 10 / 14 w500 mono, letter-spacing .18em — 區塊標籤、年代／地點行、時間戳.
  static const TextStyle microLabel = TextStyle(
    fontSize: 10,
    height: 14 / 10,
    fontWeight: FontWeight.w500,
    letterSpacing: 1.8,
    fontFamily: 'monospace',
    fontFamilyFallback: ['Roboto Mono', 'Menlo', 'Courier New'],
  );

  /// 12 mono — 帳本動作欄、座標、ID.
  static const TextStyle mono = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    fontFamily: 'monospace',
    fontFamilyFallback: ['Roboto Mono', 'Menlo', 'Courier New'],
  );
}

/// Builds the app theme (spec §1.3). Replaces `ColorScheme.fromSeed` in
/// `main.dart`.
ThemeData wallTheme() {
  final base = ThemeData(colorScheme: wallScheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: wallScheme.surface,
    canvasColor: wallScheme.surface,
    splashFactory: InkSparkle.splashFactory,
    textTheme: base.textTheme.apply(
      bodyColor: wallScheme.onSurface,
      displayColor: wallScheme.onSurface,
    ),
    cardTheme: const CardThemeData(
      color: WallColors.surfaceContainer,
      elevation: 0,
      margin: EdgeInsets.zero,
      // Without these a Card tints itself from colorScheme.surfaceTint
      // (amber) the moment anyone raises its elevation, and a filled or
      // image child paints square corners outside the radius.
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: WallColors.hairlineList,
      thickness: 1,
      space: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        // NOT Size.fromHeight(52): that is Size(infinity, 52), which becomes
        // a minWidth of infinity and throws "given an infinite size during
        // layout" in any unbounded-width parent — a bare Row in the
        // moderation queue, for one. Page-wide CTAs opt in to full width
        // with SizedBox(width: double.infinity) instead.
        minimumSize: const Size(64, 52),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
      ),
    ),
    // 送出／核准等主要動作固定使用 primary；破壞性動作用 error 外框，不用 error 實心。
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 44),
        shape: const StadiumBorder(),
        side: const BorderSide(color: WallColors.hairlineStrong),
        foregroundColor: wallScheme.onSurface,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(64, 44),
        foregroundColor: wallScheme.primary,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    chipTheme: ChipThemeData(
      // WallFilterChip draws its own container; this keeps stray M3 chips
      // (e.g. admin 管理員／已停權 chips) inside the palette.
      backgroundColor: WallColors.surfaceContainer,
      selectedColor: wallScheme.primary,
      disabledColor: WallColors.surfaceContainer,
      side: const BorderSide(color: WallColors.hairlinePanel),
      shape: const StadiumBorder(),
      showCheckmark: false,
      labelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: WallColors.chipUnselected,
      ),
      secondaryLabelStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: wallScheme.onPrimary,
      ),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: WallColors.surfaceContainer,
      hintStyle: TextStyle(color: Color(0xFFA89E91)),
      labelStyle: TextStyle(color: Color(0xFFA89E91)),
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        borderSide: BorderSide(color: WallColors.hairlinePanel),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        borderSide: BorderSide(color: WallColors.hairlinePanel),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        borderSide: BorderSide(color: Color(0xFFE0A458)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        borderSide: BorderSide(color: Color(0xFFFF8A80)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        borderSide: BorderSide(color: Color(0xFFFF8A80)),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: wallScheme.onSurface,
      iconTheme: IconThemeData(color: wallScheme.onSurface, size: 24),
      actionsIconTheme: IconThemeData(color: wallScheme.onSurface, size: 24),
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: wallScheme.onSurface,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: WallColors.surfaceContainerHigh,
      contentTextStyle: TextStyle(fontSize: 15, color: wallScheme.onSurface),
      actionTextColor: wallScheme.primary,
      behavior: SnackBarBehavior.floating,
      // A floating SnackBar's default 10px bottom inset puts it straight on
      // top of the BrowsePill (56 high over a 26 inset), swallowing taps on
      // 記憶牆/地圖/投稿 for as long as it shows. Clear the pill instead.
      insetPadding: const EdgeInsets.fromLTRB(15, 5, 15, 92),
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: WallColors.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: WallColors.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    listTileTheme: const ListTileThemeData(minVerticalPadding: 12),
  );
}
