import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

enum StudyPalette {
  pine('松林绿', Color(0xff1d4539)),
  ocean('海洋蓝', Color(0xff235eae)),
  iris('鸢尾紫', Color(0xff7956aa)),
  rose('蔷薇粉', Color(0xffad466e)),
  amber('暖琥珀', Color(0xff9b590d)),
  slate('岩石灰', Color(0xff535c63));

  const StudyPalette(this.label, this.seed);

  final String label;
  final Color seed;
}

class StudyAppearance {
  const StudyAppearance({
    this.mode = ThemeMode.system,
    this.palette = StudyPalette.pine,
  });

  factory StudyAppearance.fromJson(Map<String, Object?> value) =>
      StudyAppearance(
        mode: ThemeMode.values.firstWhere(
          (mode) => mode.name == value['mode'],
          orElse: () => ThemeMode.system,
        ),
        palette: StudyPalette.values.firstWhere(
          (palette) => palette.name == value['palette'],
          orElse: () => StudyPalette.pine,
        ),
      );

  final ThemeMode mode;
  final StudyPalette palette;

  Map<String, String> toJson() => {'mode': mode.name, 'palette': palette.name};
}

class AppearanceStore {
  const AppearanceStore(this.file);

  final File file;

  static Future<AppearanceStore> open() async => AppearanceStore(
    File.fromUri(
      (await getApplicationSupportDirectory()).uri.resolve('appearance.json'),
    ),
  );

  Future<StudyAppearance> read() async {
    try {
      if (await file.exists()) {
        final value = jsonDecode(await file.readAsString());
        if (value is Map<String, Object?>) {
          return StudyAppearance.fromJson(value);
        }
      }
    } on FileSystemException {
      return const StudyAppearance();
    } on FormatException {
      return const StudyAppearance();
    }
    return const StudyAppearance();
  }

  Future<void> write(StudyAppearance appearance) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(appearance.toJson()), flush: true);
    await temporary.rename(file.path);
  }
}

class AppearanceScope extends InheritedWidget {
  const AppearanceScope({
    super.key,
    required this.value,
    required this.onChanged,
    required super.child,
  });

  final StudyAppearance value;
  final Future<void> Function(StudyAppearance) onChanged;

  static AppearanceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>();

  @override
  bool updateShouldNotify(AppearanceScope oldWidget) =>
      value.mode != oldWidget.value.mode ||
      value.palette != oldWidget.value.palette;
}

Future<void> showAppearanceSettings(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _AppearanceDialog(),
);

class AppearanceButton extends StatelessWidget {
  const AppearanceButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (AppearanceScope.maybeOf(context) == null) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: '外观与主题',
      onPressed: () => showAppearanceSettings(context),
      icon: const Icon(Icons.palette_outlined),
    );
  }
}

class _AppearanceDialog extends StatefulWidget {
  const _AppearanceDialog();

  @override
  State<_AppearanceDialog> createState() => _AppearanceDialogState();
}

class _AppearanceDialogState extends State<_AppearanceDialog> {
  var _saving = false;
  var _failed = false;

  Future<void> _apply(StudyAppearance next) async {
    if (_saving) return;
    final scope = AppearanceScope.maybeOf(context)!;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await scope.onChanged(next);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.maybeOf(context)!.value;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('外观与主题'),
        scrollable: true,
        content: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('显示模式', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (mode, icon, label) in const [
                    (ThemeMode.system, Icons.brightness_auto_outlined, '跟随系统'),
                    (ThemeMode.light, Icons.light_mode_outlined, '浅色'),
                    (ThemeMode.dark, Icons.dark_mode_outlined, '深色'),
                  ])
                    ChoiceChip(
                      avatar: Icon(icon, size: 17),
                      label: Text(label),
                      selected: appearance.mode == mode,
                      showCheckmark: false,
                      onSelected: _saving
                          ? null
                          : (selected) {
                              if (selected) {
                                _apply(
                                  StudyAppearance(
                                    mode: mode,
                                    palette: appearance.palette,
                                  ),
                                );
                              }
                            },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('主题配色', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final palette in StudyPalette.values)
                    ChoiceChip(
                      avatar: CircleAvatar(
                        backgroundColor: ColorScheme.fromSeed(
                          seedColor: palette.seed,
                          brightness: colors.brightness,
                        ).primary,
                        radius: 8,
                      ),
                      label: Text(palette.label),
                      selected: palette == appearance.palette,
                      showCheckmark: false,
                      onSelected: _saving
                          ? null
                          : (selected) {
                              if (selected) {
                                _apply(
                                  StudyAppearance(
                                    mode: appearance.mode,
                                    palette: palette,
                                  ),
                                );
                              }
                            },
                    ),
                ],
              ),
              if (_failed) ...[
                const SizedBox(height: 12),
                Text('无法保存外观，请重试。', style: TextStyle(color: colors.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
