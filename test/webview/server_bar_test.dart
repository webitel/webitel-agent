import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/webview/server_bar.dart';

void main() {
  test('origin hides path, query and token', () {
    expect(
      serverOrigin(
        Uri.parse('https://desk.example.com/app/auth?accessToken=test-token'),
      ),
      'https://desk.example.com',
    );
    expect(
      serverOrigin(Uri.parse('https://desk.example.com:8443/x')),
      'https://desk.example.com:8443',
    );
    expect(
      serverOrigin(Uri.parse('https://[2001:db8::1]:8443/app')),
      'https://[2001:db8::1]:8443',
    );
  });

  Future<void> pump(WidgetTester tester, String url) => tester.pumpWidget(
    MaterialApp(home: Scaffold(body: ServerBar(uri: Uri.parse(url)))),
  );

  testWidgets('shows the server the login page comes from', (tester) async {
    await pump(tester, 'https://desk.example.com/app/auth');
    expect(find.text('https://desk.example.com'), findsOneWidget);
    expect(find.byKey(const Key('server-secure')), findsOneWidget);
  });

  testWidgets('marks a page that is not https', (tester) async {
    await pump(tester, 'http://other.example.com/login');
    expect(find.text('http://other.example.com'), findsOneWidget);
    expect(find.byKey(const Key('server-insecure')), findsOneWidget);
  });
}
