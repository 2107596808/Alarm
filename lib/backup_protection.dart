import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pointycastle/export.dart'
    show
        AEADParameters,
        AESEngine,
        GCMBlockCipher,
        KeyParameter,
        Scrypt,
        ScryptParameters;

const _format = 'StudyAlarm.encrypted-backup';
const _version = 1;

bool isProtectedBackup(List<int> bytes) {
  try {
    final value = jsonDecode(utf8.decode(bytes));
    return value is Map && value['format'] == _format;
  } on FormatException {
    return false;
  }
}

Future<Uint8List> protectBackup(Uint8List data, String password) =>
    Isolate.run(() {
      final random = Random.secure();
      Uint8List randomBytes(int count) =>
          Uint8List.fromList(List.generate(count, (_) => random.nextInt(256)));
      final salt = randomBytes(16);
      final nonce = randomBytes(12);
      final cipher = _cipher(true, password, salt, nonce);
      return Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': _format,
            'version': _version,
            'salt': base64Encode(salt),
            'nonce': base64Encode(nonce),
            'data': base64Encode(cipher.process(data)),
          }),
        ),
      );
    });

Future<Uint8List> unlockBackup(Uint8List data, String password) =>
    Isolate.run(() {
      try {
        final json = jsonDecode(utf8.decode(data));
        if (json case {
          'format': _format,
          'version': _version,
          'salt': final String saltValue,
          'nonce': final String nonceValue,
          'data': final String dataValue,
        }) {
          final salt = base64Decode(saltValue);
          final nonce = base64Decode(nonceValue);
          final bytes = base64Decode(dataValue);
          if (salt.length == 16 && nonce.length == 12 && bytes.length >= 16) {
            return _cipher(false, password, salt, nonce).process(bytes);
          }
        }
        throw const FormatException();
      } on Object {
        throw const FormatException('备份口令错误，或文件已损坏、不受支持。');
      }
    });

GCMBlockCipher _cipher(
  bool encrypt,
  String password,
  Uint8List salt,
  Uint8List nonce,
) {
  final derivator = Scrypt()..init(ScryptParameters(1 << 15, 8, 1, 32, salt));
  final key = derivator.process(Uint8List.fromList(utf8.encode(password)));
  return GCMBlockCipher(AESEngine())..init(
    encrypt,
    AEADParameters(
      KeyParameter(key),
      128,
      nonce,
      Uint8List.fromList(utf8.encode('$_format:$_version')),
    ),
  );
}

Future<String?> askBackupPassword(
  BuildContext context, {
  required bool creating,
}) => showDialog<String>(
  context: context,
  builder: (_) => _BackupPasswordDialog(creating),
);

class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog(this.creating);
  final bool creating;

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final form = GlobalKey<FormState>();
  final password = TextEditingController();

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.creating ? '设置备份口令' : '解锁备份'),
    scrollable: true,
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.creating) const Text('所选敏感数据只会写入加密备份。请单独保管备份口令，忘记后无法恢复。'),
          TextFormField(
            controller: password,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 128,
            decoration: const InputDecoration(labelText: '备份口令'),
            validator: (value) =>
                value == null ||
                    value.trim().length < (widget.creating ? 12 : 1)
                ? (widget.creating ? '请输入至少 12 个字符' : '请输入备份口令')
                : null,
          ),
          if (widget.creating)
            TextFormField(
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 128,
              decoration: const InputDecoration(labelText: '再次输入口令'),
              validator: (value) => value == password.text ? null : '两次口令不一致',
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, password.text);
          }
        },
        child: Text(widget.creating ? '加密并继续' : '解锁'),
      ),
    ],
  );
}
