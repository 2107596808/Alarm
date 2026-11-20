import 'dart:convert';

Object? parseWebValue(Object? value) {
  if (value is String) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is String && decoded != value) return parseWebValue(decoded);
      return decoded;
    } on FormatException {
      return value;
    }
  }
  return value;
}
