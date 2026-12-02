import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/main.dart';

void main() {
  testWidgets('Staff root builds without font size assertions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const PharmaFlowStaffApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
