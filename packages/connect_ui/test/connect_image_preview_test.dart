import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:connect_ui/connect_image_preview.dart';

void main() {
  testWidgets('multiple image previews load automatically and retain their futures', (tester) async {
    final a = Completer<Uint8List>();
    final b = Completer<Uint8List>();
    var loads = 0;
    Uint8List? opened;
    Widget page() => MaterialApp(home: Scaffold(body: Column(children: [
      ConnectImagePreview(key: const ValueKey('a'), load: () { loads++; return a.future; }, onOpen: (bytes) => opened = bytes),
      ConnectImagePreview(key: const ValueKey('b'), load: () { loads++; return b.future; }),
    ])));
    await tester.pumpWidget(page());
    expect(loads, 2);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    final bytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');
    a.complete(bytes);
    b.complete(bytes);
    await tester.pump();
    expect(find.byType(Image), findsNWidgets(2));
    await tester.pumpWidget(page());
    expect(loads, 2);
    await tester.tap(find.byType(Image).first);
    expect(opened, same(bytes));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed preview can be retried', (tester) async {
    var loads = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ConnectImagePreview(load: () async {
      loads++;
      throw StateError('offline');
    }))));
    await tester.pump();
    await tester.pump();
    expect(find.text('تلاش مجدد برای دریافت عکس'), findsOneWidget);
    await tester.tap(find.text('تلاش مجدد برای دریافت عکس'));
    await tester.pump();
    expect(loads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
