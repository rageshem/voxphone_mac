import 'dart:ui';

import 'package:flutter/material.dart';

import '../sip/models.dart';

/// One selectable look. Add a new style by adding a const here and listing it in [VoxStyle.all].
class VoxStyle {
  const VoxStyle({
    required this.id,
    required this.name,
    required this.blurb,
    required this.dark,
    required this.bg,
    required this.glows,
    required this.text,
    required this.text2,
    required this.muted,
    required this.faint,
    required this.line,
    required this.ink,
    required this.accent,
    required this.good,
    required this.bad,
    required this.warn,
    required this.panelBase,
    required this.panelTop,
    required this.panelBottom,
    required this.panelBorder,
    required this.keyFill,
    required this.fieldFill,
    required this.dialogBg,
    this.soft = false,
    this.blur = true,
  });

  final String id, name, blurb;
  final bool dark;
  final List<Color> bg; // three-stop background gradient
  final List<Color> glows; // three soft colour washes behind the panels
  final Color text, text2, muted, faint, line;
  final Color ink; // colour used for translucent washes (white on dark, near-black on light)
  final Color accent, good, bad, warn;
  final Color panelBase;
  final double panelTop, panelBottom; // panel fill opacity (top-left / bottom-right)
  final Color panelBorder;
  final Color keyFill;
  final Color fieldFill;
  final Color dialogBg;
  final bool soft; // embossed (neumorphic) panels and keys instead of frosted glass
  final bool blur;

  static const glassDark = VoxStyle(
    id: 'glass_dark',
    name: 'Glass dark',
    blurb: 'Frosted panels over a dark gradient.',
    dark: true,
    bg: [Color(0xF00B1220), Color(0xF0101B2E), Color(0xF0140F26)],
    glows: [Color(0x552AA7C9), Color(0x557C5CD6), Color(0x333AD6A0)],
    text: Color(0xFFEAF0FA),
    text2: Color(0xFFC9D6EA),
    muted: Color(0xFF9FB0C8),
    faint: Color(0xFF6F7F96),
    line: Color(0x1FFFFFFF),
    ink: Color(0xFFFFFFFF),
    accent: Color(0xFF2AA7C9),
    good: Color(0xFF4CC27A),
    bad: Color(0xFFEF6B6B),
    warn: Color(0xFFE9B04A),
    panelBase: Color(0xFFFFFFFF),
    panelTop: 0.13,
    panelBottom: 0.05,
    panelBorder: Color(0x29FFFFFF),
    keyFill: Color(0x19FFFFFF),
    fieldFill: Color(0x12FFFFFF),
    dialogBg: Color(0xEE141B24),
  );

  static const lightGlass = VoxStyle(
    id: 'light_glass',
    name: 'Light glass',
    blurb: 'Clear, see-through glass over a bright sky gradient.',
    dark: false,
    bg: [Color(0xFAD9ECFF), Color(0xFAE4EEFF), Color(0xFAF0E6FF)],
    glows: [Color(0xB36EC1F7), Color(0xB3A98BF5), Color(0x9972E0C2)],
    text: Color(0xFF0E1A2B),
    text2: Color(0xFF2A3A55),
    muted: Color(0xFF56677F),
    faint: Color(0xFF8493A8),
    line: Color(0x290E1A2B),
    ink: Color(0xFF0E1A2B),
    accent: Color(0xFF1F7AE0),
    good: Color(0xFF1F9D55),
    bad: Color(0xFFD64545),
    warn: Color(0xFFB7791F),
    panelBase: Color(0xFFFFFFFF),
    panelTop: 0.60,
    panelBottom: 0.28,
    panelBorder: Color(0xCCFFFFFF),
    keyFill: Color(0x99FFFFFF),
    fieldFill: Color(0x1A0E2A4A),
    dialogBg: Color(0xF2F4F8FF),
  );

  // Two looks. A style saved by an earlier version that no longer exists falls back to Glass dark (see byId).
  static const all = [glassDark, lightGlass];

  /// 'light_frost' was the earlier light style; it now opens the new Light glass. Anything unknown opens Glass dark.
  static VoxStyle byId(String? id) {
    if (id == 'light_frost') return lightGlass;
    return all.firstWhere((s) => s.id == id, orElse: () => glassDark);
  }
}

/// The palette of the style that is currently selected. Widgets rebuild when the style changes
/// (AppState notifies), so reading these getters during build always gives the active colours.
class P {
  static VoxStyle s = VoxStyle.glassDark;
  static Color get text => s.text;
  static Color get text2 => s.text2;
  static Color get muted => s.muted;
  static Color get faint => s.faint;
  static Color get line => s.line;
  static Color get accent => s.accent;
  static Color get good => s.good;
  static Color get bad => s.bad;
  static Color get warn => s.warn;
  static Color wash(double alpha) => s.ink.withValues(alpha: alpha);
}

ThemeData buildTheme(VoxStyle s) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: s.dark ? Brightness.dark : Brightness.light,
    colorScheme: ColorScheme.fromSeed(seedColor: s.accent, brightness: s.dark ? Brightness.dark : Brightness.light),
    fontFamily: 'Segoe UI',
    visualDensity: VisualDensity.compact,
  );
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    textTheme: base.textTheme.apply(bodyColor: s.text, displayColor: s.text, fontSizeFactor: 0.94),
    iconTheme: IconThemeData(color: s.text),
    dialogTheme: DialogThemeData(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: s.text, fontFamily: 'Segoe UI'),
      backgroundColor: s.dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: s.fieldFill,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      hintStyle: TextStyle(color: s.faint),
      labelStyle: TextStyle(color: s.muted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      isDense: true,
    ),
    switchTheme: const SwitchThemeData(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, insetPadding: EdgeInsets.all(12)),
    dividerColor: s.line,
    listTileTheme: ListTileThemeData(
        textColor: s.text,
        iconColor: s.text,
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
        minLeadingWidth: 28),
  );
}

/// Gradient background with soft colour glows, so the panels have something to sit on.
///
/// It also makes a theme change take effect everywhere. Many widgets read the colours from [P] while they are
/// built, and Flutter does not rebuild a widget whose own inputs are unchanged (a `const` page, for example), so
/// after a switch some parts kept the old colours. When the style changes, every widget below is rebuilt once.
/// Nothing is recreated, so the selected tab, scroll positions and typed text stay as they are.
class GlassBackground extends StatefulWidget {
  const GlassBackground({super.key, required this.child});
  final Widget child;

  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground> {
  String? _seen;

  void _rebuildBelow() {
    if (!mounted) return;
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // a new theme (a different style was chosen) rebuilds this widget
    final s = P.s;
    if (_seen != null && _seen != s.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildBelow());
    }
    _seen = s.id;
    return Stack(children: [
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.bg),
          ),
        ),
      ),
      Positioned(left: -120, top: -80, child: _glow(s.glows[0], 380)),
      Positioned(right: -140, bottom: -120, child: _glow(s.glows[1], 420)),
      Positioned(right: 160, top: 60, child: _glow(s.glows[2], 240)),
      Positioned.fill(child: widget.child),
    ]);
  }

  Widget _glow(Color c, double size) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c, Colors.transparent])),
        ),
      );
}

List<BoxShadow> softShadows({double d = 6, double blur = 14}) => [
      BoxShadow(color: const Color(0x66B4BCCB), offset: Offset(d * 0.5, d * 0.5), blurRadius: blur * 0.6),
      BoxShadow(color: const Color(0x80FFFFFF), offset: Offset(-d * 0.4, -d * 0.4), blurRadius: blur * 0.5),
    ];

/// Panel: frosted glass, light frost or embossed, depending on the selected style.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 22, this.tint, this.blur = true});
  final Widget child;
  /// false = same translucent look without the live blur of what is behind (much cheaper while scrolling).
  final bool blur;
  final EdgeInsets padding;
  final double radius;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final s = P.s;
    if (s.soft) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: tint == null ? s.panelBase : Color.alphaBlend(tint!.withValues(alpha: 0.12), s.panelBase),
          borderRadius: BorderRadius.circular(radius),
          boxShadow: softShadows(d: 8, blur: 18),
        ),
        child: child,
      );
    }
    final base = tint ?? s.panelBase;
    if (!blur || !s.blur) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [base.withValues(alpha: (s.panelTop + 0.05).clamp(0.0, 1.0)), base.withValues(alpha: (s.panelBottom + 0.05).clamp(0.0, 1.0))],
          ),
          border: Border.all(color: s.panelBorder),
        ),
        child: child,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [base.withValues(alpha: s.panelTop), base.withValues(alpha: s.panelBottom)],
            ),
            border: Border.all(color: s.panelBorder),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Round glass button with an optional caption.
class GlassButton extends StatefulWidget {
  const GlassButton({
    super.key,
    this.icon,
    this.label,
    this.caption,
    required this.onTap,
    this.color,
    this.size = 64,
    this.active = false,
    this.tooltip,
  });
  final IconData? icon;
  final String? label; // big text inside (dial pad digit)
  final String? caption; // small text under the label
  final VoidCallback? onTap;
  final Color? color;
  final double size;
  final bool active;
  final String? tooltip;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final s = P.s;
    final c = widget.color;
    final enabled = widget.onTap != null;
    final fg = c != null ? Colors.white : s.text;

    Color fill;
    Border? border;
    List<BoxShadow>? shadow;
    if (s.soft) {
      fill = c != null
          ? c.withValues(alpha: _down ? 0.85 : 1)
          : (widget.active ? Color.alphaBlend(s.accent.withValues(alpha: 0.2), s.keyFill) : s.keyFill);
      shadow = _down ? softShadows(d: 2, blur: 5) : softShadows(d: _hover ? 7 : 5, blur: 11);
      border = widget.active ? Border.all(color: s.accent, width: 1.5) : null;
    } else {
      final a = widget.active ? 0.34 : (_down ? 0.28 : (_hover ? 0.2 : (c != null ? 0.3 : 0)));
      fill = c != null ? c.withValues(alpha: a + (s.dark ? 0 : 0.2)) : (widget.active ? s.accent.withValues(alpha: 0.28) : s.keyFill);
      if (c == null && (_hover || _down)) fill = Color.alphaBlend(s.ink.withValues(alpha: _down ? 0.14 : 0.07), fill);
      border = Border.all(color: (c ?? s.ink).withValues(alpha: widget.active ? 0.8 : 0.22));
    }

    Widget disc = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: fill, border: border, boxShadow: shadow),
      alignment: Alignment.center,
      child: widget.icon != null
          ? Icon(widget.icon, size: widget.size * 0.4, color: fg)
          : Column(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label ?? '',
                  style: TextStyle(fontSize: widget.size * 0.36, fontWeight: FontWeight.w500, height: 1, color: fg)),
              if (widget.caption != null)
                Text(widget.caption!, style: TextStyle(fontSize: widget.size * 0.14, letterSpacing: 1.2, color: s.muted)),
            ]),
    );
    if (!s.soft && s.blur) {
      disc = ClipOval(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: disc));
    }

    final w = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.95 : 1,
          duration: const Duration(milliseconds: 90),
          child: Opacity(opacity: enabled ? 1 : 0.4, child: disc),
        ),
      ),
    );
    return widget.tooltip == null ? w : Tooltip(message: widget.tooltip!, child: w);
  }
}

Color regColor(RegState s) => switch (s) {
      RegState.ok => P.good,
      RegState.registering => P.warn,
      RegState.failed => P.bad,
      RegState.off => P.faint,
    };

String regLabel(RegState s) => switch (s) {
      RegState.ok => 'Registered',
      RegState.registering => 'Registering…',
      RegState.failed => 'Failed',
      RegState.off => 'Offline',
    };

String fmtDuration(int s) {
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, x = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(x)}' : '${two(m)}:${two(x)}';
}
