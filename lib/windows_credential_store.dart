import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

class WindowsCredentialStore {
  WindowsCredentialStore(this.directory);

  final Future<Directory> Function() directory;
  static const _legacy = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  static const _cryptProtectUiForbidden = 0x1;

  Future<File> _file() async =>
      File('${(await directory()).path}/flutter_secure_storage.dat');

  Future<Map<String, String>> _read(File file) async {
    final Uint8List encrypted;
    try {
      encrypted = await file.readAsBytes();
    } on PathNotFoundException {
      return {};
    }
    final plain = _protect(encrypted, encrypt: false);
    try {
      return Map<String, String>.from(jsonDecode(utf8.decode(plain)) as Map);
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }

  Future<String?> read(String key) async {
    final items = await _read(await _file());
    return items[key] ??
        await _legacy.invokeMethod<String>('read', {'key': key});
  }

  Future<void> write(String key, String? value) async {
    final file = await _file();
    final items = await _read(file);
    if (value == null) {
      await _legacy.invokeMethod<void>('delete', {'key': key});
      if (items.remove(key) == null) return;
    } else {
      if (items[key] == value) return;
      items[key] = value;
    }
    final plain = utf8.encode(jsonEncode(items));
    try {
      final encrypted = _protect(plain, encrypt: true);
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.$pid.tmp');
      try {
        await temporary.writeAsBytes(encrypted, flush: true);
        await temporary.rename(file.path);
      } finally {
        await temporary.delete().catchError((Object _) => temporary);
      }
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }

  static Uint8List _protect(Uint8List bytes, {required bool encrypt}) =>
      using((arena) {
        final inputBytes = arena<Uint8>(bytes.length);
        final inputData = inputBytes.asTypedList(bytes.length);
        inputData.setAll(0, bytes);
        final input = arena<CRYPT_INTEGER_BLOB>();
        final output = arena<CRYPT_INTEGER_BLOB>();
        input.ref
          ..cbData = bytes.length
          ..pbData = inputBytes;
        try {
          final success = encrypt
              ? CryptProtectData(
                  input,
                  nullptr,
                  nullptr,
                  nullptr,
                  nullptr,
                  _cryptProtectUiForbidden,
                  output,
                )
              : CryptUnprotectData(
                  input,
                  nullptr,
                  nullptr,
                  nullptr,
                  nullptr,
                  _cryptProtectUiForbidden,
                  output,
                );
          if (success == 0) throw WindowsException(GetLastError());
          if (output.ref.pbData == nullptr) {
            throw WindowsException(ERROR_OUTOFMEMORY);
          }
          return Uint8List.fromList(
            output.ref.pbData.asTypedList(output.ref.cbData),
          );
        } finally {
          inputData.fillRange(0, inputData.length, 0);
          if (output.ref.pbData != nullptr) {
            final outputData = output.ref.pbData.asTypedList(output.ref.cbData);
            outputData.fillRange(0, outputData.length, 0);
            LocalFree(output.ref.pbData);
          }
        }
      });
}
