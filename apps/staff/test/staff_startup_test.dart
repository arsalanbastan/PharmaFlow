import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/main.dart';
import '../lib/core/auth/staff_login_page.dart';

void main() {
  testWidgets('Staff root reaches login without font size assertions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const PharmaFlowStaffApp());
    expect(tester.takeException(), isNull);
    for (var i = 0; i < 30 && find.byType(StaffLoginPage).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
    expect(find.byType(StaffLoginPage), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
