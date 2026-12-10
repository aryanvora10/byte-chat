//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ---- fonts ----------------------------------------------------------------

/// A bundled typeface, with where it came from.
///
/// Every one is under the SIL Open Font License 1.1, which allows bundling
/// in an app; the licence texts ship with the app and appear on the credits
/// screen. None is fetched at runtime — a font download is a request to a
/// third party every time the app opens.
/// Fonts ship in this package, so Flutter registers them under its name.
const String _pkg = 'packages/bytechat_ui/';

enum AppFont {
  jetbrainsMono(
    family: '${_pkg}JetBrainsMono',
    label: 'JetBrains Mono',
    author: 'JetBrains',
    source: 'https://github.com/JetBrains/JetBrainsMono',
    body: true,
    weight: 420,
  ),
  ibmPlexMono(
    family: '${_pkg}IBMPlexMono',
    label: 'IBM Plex Mono',
    author: 'IBM / Mike Abbink',
    source: 'https://github.com/IBM/plex',
    body: true,
  ),
  commitMono(
    family: '${_pkg}CommitMono',
    label: 'Commit Mono',
    author: 'Eigil Nikolajsen',
    source: 'https://commitmono.com',
    body: true,
  ),
  atkinsonMono(
    family: '${_pkg}AtkinsonMono',
    label: 'Atkinson Hyperlegible Mono',
    author: 'Braille Institute',
    source: 'https://fonts.google.com/specimen/Atkinson+Hyperlegible+Mono',
    body: true,
    weight: 420,
  ),
  spaceGrotesk(
    family: '${_pkg}SpaceGrotesk',
    label: 'Space Grotesk',
    author: 'Florian Karsten',
    source: 'https://fonts.google.com/specimen/Space+Grotesk',
    body: true,
    weight: 430,
  ),
  martianMono(
    family: '${_pkg}MartianMono',
    label: 'Martian Mono',
    author: 'Evil Martians',
    source: 'https://fonts.google.com/specimen/Martian+Mono',
    body: true,
    weight: 400,
    scale: 0.94,
  ),
  oxanium(
    family: '${_pkg}Oxanium',
    label: 'Oxanium',
    author: 'Severin Meyer',
    source: 'https://fonts.google.com/specimen/Oxanium',
    weight: 650,
  ),
  chakraPetch(
    family: '${_pkg}ChakraPetch',
    label: 'Chakra Petch',
    author: 'Cadson Demak',
    source: 'https://fonts.google.com/specimen/Chakra+Petch',
  ),
  spaceMono(
    family: '${_pkg}SpaceMono',
    label: 'Space Mono',
    author: 'Colophon Foundry',
    source: 'https://fonts.google.com/specimen/Space+Mono',
    scale: 0.95,
  ),
  departureMono(
    family: '${_pkg}DepartureMono',
    label: 'Departure Mono',
    author: 'Helena Zhang',
    source: 'https://departuremono.com',
    scale: 0.92,
  ),
  vt323(
    family: '${_pkg}VT323',
    label: 'VT323',
    author: 'Peter Hull',
    source: 'https://fonts.google.com/specimen/VT323',
    scale: 1.4,
  ),
  shareTechMono(
    family: '${_pkg}ShareTechMono',
    label: 'Share Tech Mono',
    author: 'Carrois Type Design, Ralph du Carrois',
    source: 'https://fonts.google.com/specimen/Share+Tech+Mono',
    scale: 1.05,
  ),
  silkscreen(
    family: '${_pkg}Silkscreen',
    label: 'Silkscreen',
    author: 'Jason Kottke',
    source: 'https://fonts.google.com/specimen/Silkscreen',
    scale: 0.82,
  ),
  pixelify(
    family: '${_pkg}PixelifySans',
    label: 'Pixelify Sans',
    author: 'Stefie Justprince',
    source: 'https://fonts.google.com/specimen/Pixelify+Sans',
    weight: 500,
  );

  const AppFont({
    required this.family,
    required this.label,
    required this.author,
    required this.source,
    this.body = false,
    this.weight,
    this.scale = 1,
  });

  final String family;
  final String label;
  final String author;
  final String source;

  /// Readable enough for message text. The rest are for headings only.
  final bool body;

  /// For variable fonts: the weight to draw at.
  final double? weight;

  /// Some faces run small or large at a given size; this evens them out.
  final double scale;

  static List<AppFont> get bodyFonts =>
      values.where((f) => f.body).toList(growable: false);

  /// The display faces a reader can put on headings.
  static List<AppFont> get headingFonts =>
      values.where((f) => !f.body).toList(growable: false);

  List<FontVariation>? variationsAt(double? weight) {
    final w = weight ?? this.weight;
    return w == null ? null : [FontVariation('wght', w)];
  }
}

// ---- backgrounds ----------------------------------------------------------

/// What is drawn behind the screens. Always under content — message text is
/// never laid over an effect.
enum Backdrop {
  solid('plain', motion: false),
  scanlines('scanlines', motion: false),
  rain('digital rain', motion: true),
  stars('starfield', motion: true),
  grid('horizon grid', motion: true),
  mesh('gradient drift', motion: true),
  grain('grain', motion: false),
  circuit('circuit board', motion: false),
  topography('topography', motion: false),
  graph('graph paper', motion: false);

  const Backdrop(this.label, {required this.motion});

  final String label;

  /// Whether it moves when motion is allowed.
  final bool motion;
}

/// How much moves.
enum MotionLevel {
  full('full'),
  reduced('reduced'),
  off('off');

  const MotionLevel(this.label);
  final String label;
}

// ---- palettes and shape ---------------------------------------------------

@immutable
class PixelPalette {
  const PixelPalette({
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.ink,
    required this.inkDim,
    required this.accent,
    required this.onAccent,
    required this.accentAlt,
    required this.danger,
    required this.warn,
    required this.ok,
    required this.border,
    this.isLight = false,
  });

  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color ink;
  final Color inkDim;
  final Color accent;
  final Color onAccent;
  final Color accentAlt;
  final Color danger;
  final Color warn;
  final Color ok;
  final Color border;
  final bool isLight;

  Color get accentFill => Color.lerp(accent, background, 0.16)!;

  List<Color> get swatches => [background, surface, ink, accent, accentAlt];
}

/// How a card or panel is finished.
enum CardFinish {
  /// A flat panel with a hairline.
  plain,

  /// A coloured strip down the left edge: a cassette label.
  strip,

  /// Raised and sunken edges, as on a 1995 desktop.
  bevel,

  /// A hard offset shadow with no blur, as in brutalist print.
  shadow,

  /// A soft top highlight, as on glossy 2000s chrome.
  gloss,
}

@immutable
class StyleShape {
  const StyleShape({
    required this.radius,
    this.border = 1,
    this.finish = CardFinish.plain,
    this.titleBar = false,
  });

  final double radius;
  final double border;
  final CardFinish finish;

  /// The app bar as a filled title bar in the accent colour.
  final bool titleBar;

  BorderRadius get corners => BorderRadius.circular(radius);
}

/// How things move in a style.
@immutable
class StyleMotion {
  const StyleMotion({
    this.page = const Duration(milliseconds: 300),
    this.curve = const Cubic(0.2, 0, 0, 1),
    this.typeTitles = false,
    this.scrambleTitles = false,
  });

  final Duration page;
  final Curve curve;

  /// Screen titles type themselves out once per visit.
  final bool typeTitles;

  /// Screen titles resolve out of random glyphs.
  final bool scrambleTitles;
}

// ---- styles ---------------------------------------------------------------

enum StyleId {
  phosphor,
  matrix,
  amber,
  synthwave,
  cassette,
  desktop95,
  aqua,
  paper,
}

/// One whole look: colours, type, shape, backdrop and motion.
///
/// Readability comes first in every one of them. Message text is a tinted
/// near-white or near-black, not the saturated accent, and is set in a face
/// built for reading at 15–16sp. Pixel and display faces are for headings.
@immutable
class UiStyle {
  const UiStyle({
    required this.id,
    required this.label,
    required this.mood,
    required this.palette,
    required this.body,
    required this.display,
    required this.shape,
    required this.backdrop,
    this.displayWeight,
    this.motion = const StyleMotion(),
  });

  final StyleId id;
  final String label;
  final String mood;
  final PixelPalette palette;
  final AppFont body;
  final AppFont display;
  final double? displayWeight;
  final StyleShape shape;
  final Backdrop backdrop;
  final StyleMotion motion;
}

class UiStyles {
  UiStyles._();

  static const UiStyle phosphor = UiStyle(
    id: StyleId.phosphor,
    label: 'phosphor',
    mood: 'late-night green CRT, calm',
    body: AppFont.jetbrainsMono,
    display: AppFont.vt323,
    shape: StyleShape(radius: 4),
    backdrop: Backdrop.scanlines,
    motion: StyleMotion(typeTitles: true),
    palette: PixelPalette(
      background: Color(0xFF0A0F0A),
      surface: Color(0xFF111A12),
      surfaceAlt: Color(0xFF18241A),
      ink: Color(0xFFC8F5C8),
      inkDim: Color(0xFF7FB98A),
      accent: Color(0xFF33FF66),
      onAccent: Color(0xFF0A0F0A),
      accentAlt: Color(0xFF9BE564),
      danger: Color(0xFFFF6B5E),
      warn: Color(0xFFFFC94D),
      ok: Color(0xFF5CE68A),
      border: Color(0xFF2A4A30),
    ),
  );

  static const UiStyle matrix = UiStyle(
    id: StyleId.matrix,
    label: 'matrix',
    mood: 'black glass, falling code',
    body: AppFont.commitMono,
    display: AppFont.shareTechMono,
    shape: StyleShape(radius: 2),
    backdrop: Backdrop.rain,
    motion: StyleMotion(scrambleTitles: true),
    palette: PixelPalette(
      background: Color(0xFF000000),
      surface: Color(0xFF06110A),
      surfaceAlt: Color(0xFF0B1C11),
      ink: Color(0xFFD6FFE0),
      inkDim: Color(0xFF6FCF8A),
      accent: Color(0xFF00FF41),
      onAccent: Color(0xFF000000),
      accentAlt: Color(0xFF3FD06A),
      danger: Color(0xFFFF5C5C),
      warn: Color(0xFFE6D84A),
      ok: Color(0xFF00FF41),
      border: Color(0xFF0F3B1C),
    ),
  );

  static const UiStyle amber = UiStyle(
    id: StyleId.amber,
    label: 'amber',
    mood: 'warm survival terminal',
    body: AppFont.ibmPlexMono,
    display: AppFont.departureMono,
    shape: StyleShape(radius: 2),
    backdrop: Backdrop.topography,
    motion: StyleMotion(typeTitles: true),
    palette: PixelPalette(
      background: Color(0xFF120C04),
      surface: Color(0xFF1C1408),
      surfaceAlt: Color(0xFF271C0C),
      ink: Color(0xFFFFD9A0),
      inkDim: Color(0xFFC9A46A),
      accent: Color(0xFFFFB000),
      onAccent: Color(0xFF120C04),
      accentAlt: Color(0xFFFF8A3D),
      danger: Color(0xFFFF6B57),
      warn: Color(0xFFFFE066),
      ok: Color(0xFFB8E07A),
      border: Color(0xFF4A3618),
    ),
  );

  static const UiStyle synthwave = UiStyle(
    id: StyleId.synthwave,
    label: 'synthwave',
    mood: 'neon dusk on the outrun grid',
    body: AppFont.spaceGrotesk,
    display: AppFont.oxanium,
    shape: StyleShape(radius: 12),
    backdrop: Backdrop.grid,
    motion: StyleMotion(curve: Cubic(0.05, 0.7, 0.1, 1)),
    palette: PixelPalette(
      background: Color(0xFF140A26),
      surface: Color(0xFF1E1236),
      surfaceAlt: Color(0xFF2A1A4A),
      ink: Color(0xFFF3EAFF),
      inkDim: Color(0xFFB9A6DA),
      accent: Color(0xFFFF4FD8),
      onAccent: Color(0xFF140A26),
      accentAlt: Color(0xFF2DE2E6),
      danger: Color(0xFFFF5577),
      warn: Color(0xFFFFB86B),
      ok: Color(0xFF5CF2B0),
      border: Color(0xFF4A2F7A),
    ),
  );

  static const UiStyle cassette = UiStyle(
    id: StyleId.cassette,
    label: 'cassette',
    mood: 'Nostromo console, labelled and mechanical',
    body: AppFont.martianMono,
    display: AppFont.martianMono,
    displayWeight: 700,
    shape: StyleShape(radius: 6, finish: CardFinish.strip),
    backdrop: Backdrop.graph,
    motion: StyleMotion(
      page: Duration(milliseconds: 150),
      curve: Cubic(0.3, 0, 1, 1),
    ),
    palette: PixelPalette(
      background: Color(0xFF16161A),
      surface: Color(0xFF202024),
      surfaceAlt: Color(0xFF2A2A2F),
      ink: Color(0xFFECE7DC),
      inkDim: Color(0xFFA8A397),
      accent: Color(0xFFFF6A13),
      onAccent: Color(0xFF16161A),
      accentAlt: Color(0xFFE8C547),
      danger: Color(0xFFFF5A4E),
      warn: Color(0xFFE8C547),
      ok: Color(0xFF7BC47F),
      border: Color(0xFF3A3A40),
    ),
  );

  /// The 1995 desktop. Text sits on the silver window face, never on the
  /// teal desktop, which fails contrast for body text; the teal survives as
  /// a second accent and the navy as the title bar.
  static const UiStyle desktop95 = UiStyle(
    id: StyleId.desktop95,
    label: 'desktop 95',
    mood: 'bevelled chrome, nostalgic',
    body: AppFont.spaceGrotesk,
    display: AppFont.silkscreen,
    shape: StyleShape(
      radius: 0,
      border: 2,
      finish: CardFinish.bevel,
      titleBar: true,
    ),
    backdrop: Backdrop.solid,
    motion: StyleMotion(page: Duration(milliseconds: 90)),
    palette: PixelPalette(
      isLight: true,
      background: Color(0xFFC0C0C0),
      surface: Color(0xFFD4D0C8),
      surfaceAlt: Color(0xFFFFFFFF),
      ink: Color(0xFF000000),
      inkDim: Color(0xFF3C3C3C),
      accent: Color(0xFF000080),
      onAccent: Color(0xFFFFFFFF),
      accentAlt: Color(0xFF006B6B),
      danger: Color(0xFFA00000),
      warn: Color(0xFF6B4F00),
      ok: Color(0xFF006400),
      border: Color(0xFF808080),
    ),
  );

  static const UiStyle aqua = UiStyle(
    id: StyleId.aqua,
    label: 'aqua night',
    mood: 'glossy 2000s chrome after dark',
    body: AppFont.atkinsonMono,
    display: AppFont.spaceGrotesk,
    displayWeight: 650,
    shape: StyleShape(radius: 18, finish: CardFinish.gloss),
    backdrop: Backdrop.mesh,
    motion: StyleMotion(
      page: Duration(milliseconds: 420),
      curve: Cubic(0.05, 0.7, 0.1, 1),
    ),
    palette: PixelPalette(
      background: Color(0xFF061826),
      surface: Color(0xFF0C2436),
      surfaceAlt: Color(0xFF123149),
      ink: Color(0xFFE6F6FF),
      inkDim: Color(0xFF9CC3D9),
      accent: Color(0xFF4FD1FF),
      onAccent: Color(0xFF061826),
      accentAlt: Color(0xFF7CF29A),
      danger: Color(0xFFFF6E7A),
      warn: Color(0xFFFFD166),
      ok: Color(0xFF7CF29A),
      border: Color(0xFF25506E),
    ),
  );

  static const UiStyle paper = UiStyle(
    id: StyleId.paper,
    label: 'brutalist paper',
    mood: 'e-ink, blunt, high contrast',
    body: AppFont.ibmPlexMono,
    display: AppFont.spaceMono,
    shape: StyleShape(radius: 0, border: 2, finish: CardFinish.shadow),
    backdrop: Backdrop.grain,
    motion: StyleMotion(page: Duration(milliseconds: 180)),
    palette: PixelPalette(
      isLight: true,
      background: Color(0xFFF2EFE6),
      surface: Color(0xFFFBF9F3),
      surfaceAlt: Color(0xFFE6E1D3),
      ink: Color(0xFF1A1A1A),
      inkDim: Color(0xFF55524A),
      accent: Color(0xFF1F3FFF),
      onAccent: Color(0xFFFFFFFF),
      accentAlt: Color(0xFFB8321A),
      danger: Color(0xFFB3261E),
      warn: Color(0xFF7A5000),
      ok: Color(0xFF2E6B2E),
      border: Color(0xFF1A1A1A),
    ),
  );

  static const List<UiStyle> all = [
    phosphor,
    matrix,
    amber,
    synthwave,
    cassette,
    desktop95,
    aqua,
    paper,
  ];

  static UiStyle byId(StyleId id) =>
      all.firstWhere((s) => s.id == id, orElse: () => phosphor);

  /// The skins of earlier versions, mapped to their nearest style, so an
  /// update does not throw away what someone chose.
  static StyleId fromLegacySkin(String name) => switch (name) {
    'matrix' || 'terminal' => StyleId.matrix,
    'rust' => StyleId.amber,
    'orchid' => StyleId.synthwave,
    'ashes' => StyleId.cassette,
    'void_' => StyleId.aqua,
    'paper' => StyleId.paper,
    _ => StyleId.phosphor,
  };
}

// ---- what is chosen, resolved ---------------------------------------------

/// A style with the owner's overrides applied.
@immutable
class Look {
  const Look({
    required this.style,
    this.bodyOverride,
    this.displayOverride,
    this.backdropOverride,
    this.motionLevel = MotionLevel.full,
  });

  final UiStyle style;
  final AppFont? bodyOverride;
  final AppFont? displayOverride;
  final Backdrop? backdropOverride;
  final MotionLevel motionLevel;

  PixelPalette get palette => style.palette;
  AppFont get body => bodyOverride ?? style.body;
  AppFont get display => displayOverride ?? style.display;

  /// The style tunes the weight of its own heading face; a face the reader
  /// picked is drawn at its own default.
  double? get displayWeight =>
      displayOverride == null ? style.displayWeight : null;
  Backdrop get backdrop => backdropOverride ?? style.backdrop;
  StyleShape get shape => style.shape;

  Look copyWith({
    UiStyle? style,
    AppFont? bodyOverride,
    bool clearBody = false,
    AppFont? displayOverride,
    bool clearDisplay = false,
    Backdrop? backdropOverride,
    bool clearBackdrop = false,
    MotionLevel? motionLevel,
  }) => Look(
    style: style ?? this.style,
    bodyOverride: clearBody ? null : (bodyOverride ?? this.bodyOverride),
    displayOverride: clearDisplay
        ? null
        : (displayOverride ?? this.displayOverride),
    backdropOverride: clearBackdrop
        ? null
        : (backdropOverride ?? this.backdropOverride),
    motionLevel: motionLevel ?? this.motionLevel,
  );
}

@immutable
class LookTheme extends ThemeExtension<LookTheme> {
  const LookTheme(this.look);

  final Look look;

  @override
  LookTheme copyWith({Look? look}) => LookTheme(look ?? this.look);

  @override
  LookTheme lerp(ThemeExtension<LookTheme>? other, double t) {
    if (other is! LookTheme) return this;
    return t < 0.5 ? this : other;
  }
}

extension LookContext on BuildContext {
  Look get look =>
      Theme.of(this).extension<LookTheme>()?.look ??
      const Look(style: UiStyles.phosphor);

  PixelPalette get pal => look.palette;

  StyleShape get shape => look.shape;
}

// ---- the theme ------------------------------------------------------------

class AppTheme {
  AppTheme._();

  static const double hair = 1;
  static const double frame = 2;

  static SystemUiOverlayStyle overlayFor(PixelPalette p) {
    final icons = p.isLight ? Brightness.dark : Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: p.isLight ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: p.background,
      systemNavigationBarIconBrightness: icons,
    );
  }

  /// The type scale. Body text at 16sp with 1.45 line height; nothing that
  /// must be read goes below 12sp; labels are uppercase with a little
  /// tracking, in the reading face, not a pixel face.
  static TextTheme textFor(Look look) {
    final p = look.palette;
    final body = look.body;
    final display = look.display;
    final bodyVar = body.variationsAt(null);
    final strongVar = body.variationsAt(
      body.weight == null ? null : (body.weight! + 180).clamp(100, 900),
    );
    final displayVar = display.variationsAt(look.displayWeight);

    TextStyle heading(double size, Color color) => TextStyle(
      fontFamily: display.family,
      fontVariations: displayVar,
      fontWeight: display.weight == null && look.displayWeight != null
          ? FontWeight.w700
          : null,
      fontSize: size * display.scale,
      height: 1.2,
      color: color,
    );

    TextStyle label(double size, Color color) => TextStyle(
      fontFamily: body.family,
      fontVariations: strongVar,
      fontWeight: body.weight == null ? FontWeight.w600 : null,
      fontSize: size * body.scale,
      letterSpacing: 0.7,
      height: 1.3,
      color: color,
    );

    TextStyle read(double size, Color color) => TextStyle(
      fontFamily: body.family,
      fontVariations: bodyVar,
      fontSize: size * body.scale,
      height: 1.45,
      color: color,
    );

    // A name or a card's title: the reading face, semibold, at reading
    // size — never a tracked label, so names read the same everywhere.
    TextStyle strong(double size, Color color) => TextStyle(
      fontFamily: body.family,
      fontVariations: strongVar,
      fontWeight: body.weight == null ? FontWeight.w600 : null,
      fontSize: size * body.scale,
      height: 1.3,
      color: color,
    );

    // Few sizes, far enough apart to read as different on purpose. Sizes a
    // point or two apart looked like mistakes, so every role below shares
    // one of: 28 / 24 / 20 for headings, 16 for reading and names, 13 for
    // secondary text, 12 for labels and buttons, 11 for times.
    return TextTheme(
      displayLarge: heading(28, p.accent),
      displayMedium: heading(24, p.accent),
      displaySmall: heading(20, p.ink),
      titleLarge: heading(20, p.ink),
      titleMedium: strong(16, p.ink),
      titleSmall: label(12, p.inkDim),
      labelLarge: label(12, p.ink),
      labelMedium: label(12, p.inkDim),
      labelSmall: label(11, p.inkDim),
      bodyLarge: read(16, p.ink),
      bodyMedium: read(16, p.ink),
      bodySmall: read(13, p.inkDim),
    );
  }

  static ThemeData build(Look look) {
    final p = look.palette;
    final shape = look.shape;
    final corners = shape.corners;
    final base = p.isLight ? ThemeData.light() : ThemeData.dark();
    final text = textFor(look);

    OutlineInputBorder fieldBorder(Color c, [double w = hair]) =>
        OutlineInputBorder(
          borderRadius: corners,
          borderSide: BorderSide(color: c, width: w),
        );

    final roundRect = RoundedRectangleBorder(
      borderRadius: corners,
      side: BorderSide(color: p.border, width: hair),
    );

    return base.copyWith(
      extensions: [LookTheme(look)],
      colorScheme: base.colorScheme.copyWith(
        brightness: p.isLight ? Brightness.light : Brightness.dark,
        primary: p.accent,
        onPrimary: p.onAccent,
        secondary: p.accentAlt,
        surface: p.surface,
        onSurface: p.ink,
        error: p.danger,
        outline: p.border,
      ),
      // Transparent, so the backdrop under the navigator shows through. Every
      // surface that carries text paints its own colour.
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: p.background,
      dividerColor: p.border,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      textTheme: text,
      primaryTextTheme: text,
      iconTheme: IconThemeData(color: p.ink),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.accent,
        selectionColor: p.accent.withValues(alpha: 0.25),
        selectionHandleColor: p.accent,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: shape.titleBar ? p.accent : p.background,
        foregroundColor: shape.titleBar ? p.onAccent : p.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleSpacing: 12,
        toolbarHeight: 58,
        systemOverlayStyle: overlayFor(p),
        iconTheme: IconThemeData(color: shape.titleBar ? p.onAccent : p.ink),
        actionsIconTheme: IconThemeData(
          color: shape.titleBar ? p.onAccent : p.ink,
        ),
        titleTextStyle: text.titleLarge?.copyWith(
          color: shape.titleBar ? p.onAccent : p.ink,
        ),
        shape: Border(
          bottom: BorderSide(color: p.border, width: hair),
        ),
      ),
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceAlt,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        hintStyle: text.bodyMedium?.copyWith(color: p.inkDim),
        labelStyle: text.labelMedium,
        floatingLabelStyle: text.labelMedium?.copyWith(color: p.accent),
        helperStyle: text.bodySmall,
        errorStyle: text.bodySmall?.copyWith(color: p.danger),
        border: fieldBorder(p.border),
        enabledBorder: fieldBorder(p.border),
        // Focus is shown in the accent: the hairline border colours in the
        // dark styles are decorative and too faint to mark focus on their own.
        focusedBorder: fieldBorder(p.accent, frame),
        errorBorder: fieldBorder(p.danger),
        focusedErrorBorder: fieldBorder(p.danger),
        disabledBorder: fieldBorder(p.border, 1),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: roundRect,
        titleTextStyle: text.labelLarge?.copyWith(color: p.accent),
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: corners),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.surface,
        contentTextStyle: text.bodyMedium,
        behavior: SnackBarBehavior.fixed,
        elevation: 0,
        shape: roundRect,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accent,
        linearTrackColor: p.surfaceAlt,
        circularTrackColor: p.surfaceAlt,
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: text.bodyMedium,
        subtitleTextStyle: text.bodySmall,
        iconColor: p.accent,
        shape: RoundedRectangleBorder(borderRadius: corners),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          textStyle: text.labelLarge,
          shape: RoundedRectangleBorder(borderRadius: corners),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: corners,
          border: Border.all(color: p.border, width: 1),
        ),
        textStyle: text.bodySmall?.copyWith(color: p.ink),
      ),
    );
  }
}
