import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _types = [
  XTypeGroup(
    label: '学习台备份 JSON',
    extensions: ['json'],
    mimeTypes: ['application/json', 'text/plain', 'application/octet-stream'],
  ),
];

const _channel = MethodChannel('study_alarm/backup_file');

class BackupInputFile {
  const BackupInputFile(this.name, this.read);
  final String name;
  final Future<Uint8List> Function(int limit, Exception tooLarge) read;
}

Future<List<BackupInputFile>> pickBackupInputs(
  List<XTypeGroup> types, {
  bool multiple = false,
}) async {
  if (Platform.isAndroid) {
    final rows = await _channel.invokeListMethod<Map>('open', {
      'multiple': multiple,
      'mimeTypes': [for (final group in types) ...?group.mimeTypes],
    });
    return [
      for (final row in rows ?? const <Map>[])
        BackupInputFile(row['name'] as String, (limit, tooLarge) async {
          try {
            final bytes = await _channel.invokeMethod<Uint8List>('read', {
              'document': row['document'],
              'limit': limit,
            });
            if (bytes == null) throw const FormatException('无法读取所选文件。');
            return bytes;
          } on PlatformException catch (problem) {
            if (problem.code == 'FILE_LIMIT') throw tooLarge;
            rethrow;
          }
        }),
    ];
  }
  final files = multiple
      ? await openFiles(acceptedTypeGroups: types)
      : [?await openFile(acceptedTypeGroups: types)];
  return [
    for (final file in files)
      BackupInputFile(file.name, (limit, tooLarge) async {
        if (await file.length() > limit) throw tooLarge;
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in file.openRead()) {
          if (bytes.length + chunk.length > limit) throw tooLarge;
          bytes.add(chunk);
        }
        return bytes.takeBytes();
      }),
  ];
}

Future<Uint8List?> openBackupFile(int limit, Exception tooLarge) async {
  final files = await pickBackupInputs(_types);
  return files.isEmpty ? null : files.single.read(limit, tooLarge);
}

Future<bool> saveBackupFile(Uint8List bytes, String name) =>
    _saveFile(bytes, name, 'save', _types);

Future<bool> saveCalendarFile(String text) => _saveFile(
  Uint8List.fromList(utf8.encode(text)),
  'StudyAlarm.ics',
  'saveCalendar',
  const [
    XTypeGroup(
      label: 'iCalendar',
      extensions: ['ics'],
      mimeTypes: ['text/calendar'],
    ),
  ],
);

Future<bool> _saveFile(
  Uint8List bytes,
  String name,
  String method,
  List<XTypeGroup> types,
) async {
  if (Platform.isAndroid) {
    final folder = await (await getTemporaryDirectory()).createTemp(
      'study-backup-',
    );
    final file = File('${folder.path}/$name');
    try {
      await file.writeAsBytes(bytes, flush: true);
      return await _channel.invokeMethod<bool>(method, {'path': file.path}) ??
          false;
    } finally {
      if (await file.exists()) await file.delete();
      await folder.delete();
    }
  }
  final target = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: types,
  );
  if (target == null) return false;
  await File(target.path).writeAsBytes(bytes, flush: true);
  return true;
}
