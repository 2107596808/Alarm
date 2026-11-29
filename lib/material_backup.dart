import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'backup_file.dart';
import 'materials.dart';

const _format = 'StudyAlarm.materials';
const _version = 1;
const _entryLimit = 1000;
const _tooLarge = MaterialProblem('资料包超过 32 MB，请分批导入或导出。');

Uint8List encodeMaterialBackup(List<CourseMaterial> materials) {
  _checkCount(materials.length);
  final output = BytesBuilder(copy: false);
  void append(String text) {
    final bytes = utf8.encode(text);
    if (output.length + bytes.length > materialFileLimit) throw _tooLarge;
    output.add(bytes);
  }

  append('{"format":"$_format","version":$_version,"materials":[');
  for (final (index, material) in materials.indexed) {
    append('${index == 0 ? '' : ','}${jsonEncode(material.toJson())}');
  }
  append(']}\n');
  return output.takeBytes();
}

List<CourseMaterial> decodeMaterialBackup(List<int> bytes) {
  if (bytes.length > materialFileLimit) throw _tooLarge;
  const invalid = MaterialProblem('资料包格式无效或版本不受支持。');
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw invalid;
  }
  if (decoded is! Map<String, dynamic> ||
      decoded['format'] != _format ||
      decoded['version'] != _version ||
      decoded['materials'] is! List) {
    throw invalid;
  }
  final rows = decoded['materials'] as List;
  _checkCount(rows.length);
  return [
    for (final (index, row) in rows.indexed)
      if (row
          case {
            'title': final String title,
            'chapter': final String chapter,
            'excerpts': final List excerpts,
          }
          when title.trim().isNotEmpty && excerpts.isNotEmpty)
        CourseMaterial('backup-$index', title.trim(), chapter.trim(), [
          for (final excerpt in excerpts)
            if (excerpt case [final String location, final String text]
                when location.trim().isNotEmpty && text.trim().isNotEmpty)
              MaterialExcerpt(location, text)
            else
              throw invalid,
        ])
      else
        throw invalid,
  ];
}

void _checkCount(int count) {
  if (count == 0) throw const MaterialProblem('资料包没有可用资料。');
  if (count > _entryLimit) {
    throw const MaterialProblem('每份资料包最多包含 1000 份资料，请分批操作。');
  }
}

Future<List<CourseMaterial>?> openMaterialBackup() async {
  final bytes = await openBackupFile(materialFileLimit, _tooLarge);
  return bytes == null ? null : decodeMaterialBackup(bytes);
}

Future<bool> saveMaterialBackup(List<CourseMaterial> materials) =>
    saveBackupFile(
      encodeMaterialBackup(materials),
      'StudyAlarm-Materials-${DateTime.now().millisecondsSinceEpoch}.json',
    );

String materialBackupKey(CourseMaterial material) =>
    sha256.convert(utf8.encode(jsonEncode(material.toJson()))).toString();
