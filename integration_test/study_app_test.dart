import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'answer_webview_cases.dart';
import 'session_cases.dart';
import 'login_cases.dart';
import 'startup_cases.dart';
import 'unipus_cases.dart';
import 'worksheet_cases.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const suite = String.fromEnvironment('ALARM_NATIVE_SUITE');
  final suites = {
    'answers': registerAnswerWebViewTests,
    'sessions': registerSessionTests,
    'login': registerLoginTests,
    'startup': registerStartupTests,
    'unipus': registerUnipusTests,
    'worksheet': registerWorksheetTests,
  };
  if (suite.isEmpty) {
    for (final register in suites.values) {
      register();
    }
  } else {
    final register = suites[suite];
    if (register == null) {
      throw ArgumentError.value(suite, 'ALARM_NATIVE_SUITE');
    }
    register();
  }
}
