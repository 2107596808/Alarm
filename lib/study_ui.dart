import 'package:flutter/material.dart';

import 'study_appearance.dart';

/// Shared visual scale. Pages reference these instead of scattering literals so
/// spacing, radii and control heights stay consistent across the app.
abstract final class StudySpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

abstract final class StudyRadius {
  static const double chip = 8;
  static const double control = 12;
  static const double card = 18;
  static const double sheet = 22;
  static const double pill = 999;
}

abstract final class StudySize {
  static const double controlHeight = 44;
  static const double icon = 20;
  static const double touchTarget = 44;
}

/// Content widths for the different page kinds.
abstract final class StudyWidth {
  static const double form = 720;
  static const double settings = 760;
  static const double content = 1040;
  static const double wide = 1260;
}

ThemeData studyTheme({
  StudyPalette palette = StudyPalette.pine,
  Brightness brightness = Brightness.light,
}) {
  final colors = ColorScheme.fromSeed(
    seedColor: palette.seed,
    brightness: brightness,
    surface: palette == StudyPalette.pine && brightness == Brightness.light
        ? const Color(0xfff2f5ee)
        : null,
  );
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(StudyRadius.control),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(StudyRadius.control),
    borderSide: BorderSide(color: colors.outlineVariant),
  );
  final theme = ThemeData(colorScheme: colors, useMaterial3: true);
  return theme.copyWith(
    scaffoldBackgroundColor: colors.surfaceContainerLow,
    appBarTheme: AppBarThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      foregroundColor: colors.onSurface,
      scrolledUnderElevation: 0,
      titleTextStyle: theme.textTheme.titleLarge?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      indicatorColor: colors.primaryContainer,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => theme.textTheme.labelSmall?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.sheet),
      ),
      titleTextStyle: theme.textTheme.titleLarge?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w700,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(StudyRadius.sheet),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.card),
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
    chipTheme: theme.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: BorderSide(color: colors.outlineVariant),
      backgroundColor: colors.surfaceContainerLowest,
      selectedColor: colors.primaryContainer,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, StudySize.controlHeight),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: BorderSide(color: colors.outlineVariant),
        minimumSize: const Size(0, StudySize.controlHeight),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: shape)),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: shape,
        minimumSize: const Size(StudySize.touchTarget, StudySize.touchTarget),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.onPrimary
            : colors.outline,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.primary
            : colors.surfaceContainerHighest,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : colors.outline,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.chip / 2),
      ),
      side: BorderSide(color: colors.outline),
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.primary
            : Colors.transparent,
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? colors.primary
            : colors.onSurfaceVariant,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.primary,
      linearTrackColor: colors.surfaceContainerHighest,
      circularTrackColor: colors.surfaceContainerHighest,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: colors.inverseSurface,
        borderRadius: BorderRadius.circular(StudyRadius.chip),
      ),
      textStyle: theme.textTheme.labelMedium?.copyWith(
        color: colors.onInverseSurface,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: StudySpace.md,
        vertical: StudySpace.sm,
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: colors.onSurfaceVariant,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.control),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLowest,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.5),
      ),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.inverseSurface,
      contentTextStyle: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onInverseSurface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(StudyRadius.control),
      ),
    ),
  );
}

/// Semantic status colours derived from the active [ColorScheme] so they follow
/// the selected palette and brightness instead of staying fixed.
enum StudyStatus {
  info,
  success,
  warning,
  error,
  pending;

  ({Color background, Color foreground}) resolve(ColorScheme colors) =>
      switch (this) {
        StudyStatus.info => (
          background: colors.secondaryContainer,
          foreground: colors.onSecondaryContainer,
        ),
        StudyStatus.success => (
          background: colors.tertiaryContainer,
          foreground: colors.onTertiaryContainer,
        ),
        StudyStatus.warning => studyWarningColors(colors.brightness),
        StudyStatus.error => (
          background: colors.errorContainer,
          foreground: colors.onErrorContainer,
        ),
        StudyStatus.pending => (
          background: colors.surfaceContainerHigh,
          foreground: colors.onSurfaceVariant,
        ),
      };
}

/// Course block palette shared by the timetable and the Android home widgets.
///
/// The hues stay fixed so a course keeps the same identity across palettes; only
/// the rendering adapts to brightness. The first four entries are the ones the
/// Android widgets can use, so keep them in sync with
/// `android/app/src/main/res/values*/timetable_widgets.xml`.
abstract final class StudyCourseColors {
  static const List<Color> light = [
    Color(0xffe5f1ea),
    Color(0xffefedf8),
    Color(0xfff8efe3),
    Color(0xffe8f0fa),
    Color(0xfff8cdc5),
    Color(0xfff8e6ab),
    Color(0xffcde9d6),
    Color(0xffffddc2),
    Color(0xffc5e9e9),
    Color(0xfff7d6e8),
  ];

  /// Matching foreground for each entry in [light].
  static const List<Color> onLight = [
    Color(0xff216d54),
    Color(0xff584ba2),
    Color(0xff8f4c1f),
    Color(0xff365d91),
    Color(0xff8c3a2c),
    Color(0xff6f5300),
    Color(0xff1f6a41),
    Color(0xff8a4a12),
    Color(0xff14646a),
    Color(0xff8a2f62),
  ];

  static const List<Color> dark = [
    Color(0xff223c33),
    Color(0xff333049),
    Color(0xff402e22),
    Color(0xff27374d),
    Color(0xff44292a),
    Color(0xff403a1c),
    Color(0xff1f3a2b),
    Color(0xff43301d),
    Color(0xff1c3a3c),
    Color(0xff42283a),
  ];

  static const List<Color> onDark = [
    Color(0xff9ad6bb),
    Color(0xffccbfff),
    Color(0xfff1bc92),
    Color(0xffa9c9f5),
    Color(0xffffc2b6),
    Color(0xffe9d48a),
    Color(0xffa6dcb9),
    Color(0xffffd0a6),
    Color(0xff9fdcde),
    Color(0xfffab6d6),
  ];

  static int indexOfTitle(String title, List<String> orderedTitles) {
    final position = orderedTitles.indexOf(title);
    if (position < 0) return 0;
    return position % light.length;
  }

  /// Resolves the block colours for [index] under [brightness].
  static ({Color background, Color foreground}) resolve(
    int index,
    Brightness brightness,
  ) {
    final position = index % light.length;
    return brightness == Brightness.dark
        ? (background: dark[position], foreground: onDark[position])
        : (background: light[position], foreground: onLight[position]);
  }
}

/// Warning keeps its amber hue so deadlines stay recognisable across palettes.
({Color background, Color foreground}) studyWarningColors(
  Brightness brightness,
) => brightness == Brightness.dark
    ? (background: const Color(0xff51360d), foreground: const Color(0xffffdfad))
    : (
        background: const Color(0xfffff0d7),
        foreground: const Color(0xff75430d),
      );

class StudyIcon extends StatelessWidget {
  const StudyIcon(this.icon, {super.key, this.size = 40});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(StudyRadius.control),
      ),
      child: Icon(
        icon,
        color: colors.onPrimaryContainer,
        size: StudySize.icon,
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(StudySpace.lg),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(StudyRadius.card),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.icon, this.action});

  final String title;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        if (icon case final glyph?) ...[
          Icon(glyph, color: theme.colorScheme.primary, size: 21),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?action,
      ],
    );
  }
}

/// Consistent empty state: icon, message and an optional next action.
class StudyEmpty extends StatelessWidget {
  const StudyEmpty(
    this.message, {
    super.key,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: StudySpace.lg,
        vertical: StudySpace.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(StudyRadius.control),
            ),
            child: Icon(icon, color: colors.onSurfaceVariant, size: 24),
          ),
          const SizedBox(height: StudySpace.md),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (action case final button?) ...[
            const SizedBox(height: StudySpace.md),
            button,
          ],
        ],
      ),
    );
  }
}

class StudyTag extends StatelessWidget {
  const StudyTag(
    this.label, {
    super.key,
    this.background,
    this.foreground,
    this.status,
  });

  final String label;
  final Color? background;
  final Color? foreground;

  /// Fills the tag from a semantic status when no explicit colours are given.
  final StudyStatus? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolved = status?.resolve(theme.colorScheme);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background ??
            resolved?.background ??
            theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(StudyRadius.chip),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: StudySpace.sm + 1,
          vertical: StudySpace.xs + 1,
        ),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: foreground ??
                resolved?.foreground ??
                theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class InlineStatus extends StatelessWidget {
  const InlineStatus(
    this.message, {
    super.key,
    this.error = false,
    this.icon,
    this.status,
  });

  final String message;
  final bool error;
  final IconData? icon;

  /// Semantic tone; falls back to [error] when omitted so existing callers keep
  /// their current appearance.
  final StudyStatus? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tone = status ?? (error ? StudyStatus.error : StudyStatus.pending);
    final resolved = tone.resolve(colors);
    final foreground = resolved.foreground;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: StudySpace.md,
          vertical: StudySpace.sm + 2,
        ),
        decoration: BoxDecoration(
          color: resolved.background,
          borderRadius: BorderRadius.circular(StudyRadius.control),
        ),
        child: Row(
          children: [
            Icon(
              icon ?? _defaultIcon(tone),
              size: 18,
              color: foreground,
            ),
            const SizedBox(width: StudySpace.sm + 1),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _defaultIcon(StudyStatus status) => switch (status) {
    StudyStatus.info => Icons.info_outline,
    StudyStatus.success => Icons.check_circle_outline,
    StudyStatus.warning => Icons.warning_amber_outlined,
    StudyStatus.error => Icons.error_outline,
    StudyStatus.pending => Icons.hourglass_empty_outlined,
  };
}
