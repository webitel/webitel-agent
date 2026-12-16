import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/presentation/dialog/config_upload.dart';

void main() {
  Future<Future<bool>> open(WidgetTester tester, {String? replaces}) async {
    late Future<bool> result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () =>
                        result = confirmConfigServer(
                          context,
                          server: 'https://desk.example.com',
                          replaces: replaces,
                        ),
                child: const Text('upload'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('upload'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('shows the server and applies only on Connect', (tester) async {
    final result = await open(tester);
    expect(
      tester
          .widget<SelectableText>(find.byKey(const Key('config-server')))
          .data,
      'https://desk.example.com',
    );
    expect(find.textContaining('signed out'), findsNothing);

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('Cancel applies nothing', (tester) async {
    final result = await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

  testWidgets('a tap outside does not confirm', (tester) async {
    final result = await open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

  testWidgets('warns when the server changes', (tester) async {
    await open(tester, replaces: 'https://old.example.com');
    expect(find.textContaining('https://old.example.com'), findsOneWidget);
    expect(find.textContaining('signed out'), findsOneWidget);
  });

  testWidgets('lists why a file was rejected', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () => showConfigRejected(context, [
                      '"server.baseUrl" must be an https:// address',
                    ]),
                child: const Text('upload'),
              ),
        ),
      ),
    );
    await tester.tap(find.text('upload'));
    await tester.pumpAndSettle();
    expect(find.text('Configuration rejected'), findsOneWidget);
    expect(find.textContaining('https:// address'), findsOneWidget);
  });
}
