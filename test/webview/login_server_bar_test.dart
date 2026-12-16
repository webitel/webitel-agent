import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/webview/login.dart';
import 'package:webitel_desk_track/webview/server_bar.dart';

import '../support/fakes.dart';

void main() {
  testWidgets('the login window names its server', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginWebView(
          url: 'https://desk.example.com/',
          storage: FakeStorage(),
        ),
      ),
    );
    expect(find.byType(ServerBar), findsOneWidget);
    expect(find.text('https://desk.example.com'), findsOneWidget);
  });
}
