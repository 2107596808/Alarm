import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// 广工教务两条登录路径的密码加密。
///
/// 两条路径的算法和输出编码都不同，不能混用：
///
/// | 路径 | 算法 | 密钥 | 输出 |
/// |---|---|---|---|
/// | 本地登录 `/new/login` | AES-128-ECB / PKCS7 | 验证码明文重复 4 次 | Hex |
/// | 统一认证 `authserver` | AES-128-CBC / PKCS7 | 登录页 `pwdEncryptSalt` | Base64 |
///
/// SSO 的两个常量必须固定，改成随机值会概率性登录失败：学校前端用随机 IV，
/// 但 IV 不随请求发给服务端，服务端按固定 IV 解密。CBC 只有第一块明文依赖
/// IV，密码位于 64 字节前缀之后，不受影响。
class GdutCryptoProblem implements Exception {
  const GdutCryptoProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// SSO 固定的 AES-CBC 初始向量。
const gdutSsoIv = 'Jisniwqjwqjwqjww';

/// SSO 固定的 64 字节明文前缀（16 字节片段重复 4 次）。
const gdutSsoPrefix =
    'J69IVxcXqvqNhvk1J69IVxcXqvqNhvk1J69IVxcXqvqNhvk1J69IVxcXqvqNhvk1';

/// 本地登录的密码加密，输出小写 Hex。
///
/// [verifycode] 是 4 位验证码明文，它同时是密码的加密密钥，所以本地登录
/// 无法绕过验证码。
String gdutEncryptLocal(String password, String verifycode) {
  final code = verifycode.trim();
  if (code.length != 4) {
    throw GdutCryptoProblem('验证码应为 4 位，收到 ${code.length} 位');
  }
  final key = Uint8List.fromList(ascii.encode(code * 4));
  final cipher = ECBBlockCipher(AESEngine())..init(true, KeyParameter(key));
  final padded = _pkcs7Pad(Uint8List.fromList(utf8.encode(password)));
  final output = Uint8List(padded.length);
  for (var offset = 0; offset < padded.length; offset += 16) {
    cipher.processBlock(padded, offset, output, offset);
  }
  return output.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

/// 统一认证的密码加密，输出 Base64。
///
/// [salt] 是登录页里的 `pwdEncryptSalt`，必须正好 16 字节。前端会先去掉
/// 首尾空白，这里保持一致。
String gdutEncryptSso(String password, String salt) {
  final key = salt.trim();
  if (key.length != 16) {
    throw GdutCryptoProblem('pwdEncryptSalt 应为 16 字节，收到 ${key.length} 字节');
  }
  final cipher = CBCBlockCipher(AESEngine())
    ..init(
      true,
      ParametersWithIV<KeyParameter>(
        KeyParameter(Uint8List.fromList(ascii.encode(key))),
        Uint8List.fromList(ascii.encode(gdutSsoIv)),
      ),
    );
  final plain = Uint8List.fromList([
    ...ascii.encode(gdutSsoPrefix),
    ...utf8.encode(password),
  ]);
  final padded = _pkcs7Pad(plain);
  final output = Uint8List(padded.length);
  for (var offset = 0; offset < padded.length; offset += 16) {
    cipher.processBlock(padded, offset, output, offset);
  }
  return base64.encode(output);
}

Uint8List _pkcs7Pad(Uint8List input) {
  final padding = 16 - input.length % 16;
  return Uint8List.fromList([...input, ...List<int>.filled(padding, padding)]);
}
