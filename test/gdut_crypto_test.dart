import 'package:flutter_test/flutter_test.dart';
import 'package:study_alarm/gdut_crypto.dart';

/// 期望值由 OpenSSL 独立计算（不是用本项目的代码算的）：
///
/// ```
/// printf 'Test1234' | openssl enc -aes-128-ecb -K <hex('abcdabcdabcdabcd')> -nosalt
/// printf '<PREFIX>Test1234' | openssl enc -aes-128-cbc \
///     -K <hex('1234567890abcdef')> -iv <hex('Jisniwqjwqjwqjww')> -nosalt | base64
/// ```
void main() {
  test('本地登录密文与 OpenSSL 一致，输出小写 Hex', () {
    final got = gdutEncryptLocal('Test1234', 'abcd');
    expect(got, 'b7ba7dbdc0d8fd8b35746b380857f05e');
    expect(got.length, 32);
    expect(got, got.toLowerCase());
  });

  test('统一认证密文与 OpenSSL 一致，输出 Base64', () {
    expect(
      gdutEncryptSso('Test1234', '1234567890abcdef'),
      '0wA3P8IcfQ9AtO7QoRh4lTHi5vYbl9/PObO5FElZ9kt0BH2WpPYZy8b8hN8Zu3e/'
      '5WeKGf4ZVtzQ46Vc9weHF5PlW/9A4cOuOKT0nClkld4=',
    );
  });

  test('统一认证的固定参数不能被改成随机值', () {
    expect(gdutSsoIv.length, 16);
    expect(gdutSsoPrefix.length, 64);
    expect(gdutSsoPrefix.substring(0, 16), 'J69IVxcXqvqNhvk1');
    expect(gdutSsoPrefix.substring(48), 'J69IVxcXqvqNhvk1');
  });

  test('固定 IV 和前缀让同一输入得到同一密文', () {
    expect(
      gdutEncryptSso('hunter2', '1234567890abcdef'),
      gdutEncryptSso('hunter2', '1234567890abcdef'),
    );
  });

  test('salt 首尾空白不影响结果，与前端 trim 一致', () {
    expect(
      gdutEncryptSso('Test1234', '  1234567890abcdef  '),
      gdutEncryptSso('Test1234', '1234567890abcdef'),
    );
  });

  test('验证码位数不对时尽早报错', () {
    expect(
      () => gdutEncryptLocal('Test1234', 'abc'),
      throwsA(
        isA<GdutCryptoProblem>().having(
          (error) => error.message,
          'message',
          contains('4 位'),
        ),
      ),
    );
  });

  test('salt 不是 16 字节时报错', () {
    expect(
      () => gdutEncryptSso('Test1234', 'tooshort'),
      throwsA(
        isA<GdutCryptoProblem>().having(
          (error) => error.message,
          'message',
          contains('16 字节'),
        ),
      ),
    );
  });

  test('验证码变化会改变密文', () {
    expect(
      gdutEncryptLocal('Test1234', 'abcd'),
      isNot(gdutEncryptLocal('Test1234', 'dcba')),
    );
  });

  test('空密码和长密码都能正确填充', () {
    expect(gdutEncryptLocal('', 'abcd').length, 32);
    expect(gdutEncryptLocal('x' * 16, 'abcd').length, 64);
    expect(gdutEncryptSso('', '1234567890abcdef').isNotEmpty, isTrue);
  });
}
