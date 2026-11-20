import 'package:integration_test/integration_test.dart';

import 'answer_webview_cases.dart';
import 'session_cases.dart';
import 'login_cases.dart';
import 'startup_cases.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerAnswerWebViewTests();
  registerSessionTests();
  registerLoginTests();
  registerStartupTests();
}
