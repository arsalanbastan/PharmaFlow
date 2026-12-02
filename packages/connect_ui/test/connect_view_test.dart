import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:connect_ui/connect_view.dart';

Future<dynamic> request(String method, String path, {Object? body, Map<String,String>? query}) async => path == '/connect/changes' ? await Completer<dynamic>().future : <dynamic>[];

void main() {
  testWidgets('notification resolves message using authenticated request', (tester) async {
    final calls = <String>[];
    Future<dynamic> targetRequest(String method, String path, {Object? body, Map<String,String>? query}) async {
      calls.add(path);
      if (path == '/connect/messages/message-1/conversation') throw StateError('not found');
      return request(method,path,body:body,query:query);
    }
    await tester.pumpWidget(MaterialApp(home:ConnectView(request:targetRequest,userId:'test',manager:false,initialMessageId:'message-1')));
    await tester.pumpAndSettle();
    expect(calls,contains('/connect/messages/message-1/conversation'));
    expect(find.text('گفتگوی مربوط به اعلان در دسترس نیست.'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final manager in [true,false]) {
    testWidgets('group actions visible only for manager: $manager', (tester) async {
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:ConnectView(request:request,userId:'test',manager:manager))));
      await tester.pumpAndSettle();
      expect(find.byTooltip('مدیریت گروه‌ها'),manager?findsOneWidget:findsNothing);
      expect(find.byTooltip('گفتگوی خصوصی جدید'),findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
