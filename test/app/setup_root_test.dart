import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/app/initializer.dart';
import 'package:webitel_desk_track/config/service.dart';
import 'package:webitel_desk_track/presentation/page/missing_config.dart';

void main() {
  test('an upload without an active server signs out', () {
    expect(
      AppInitializer.uploadChangesServer(null, 'https://a.example.com'),
      isTrue,
    );
    expect(
      AppInitializer.uploadChangesServer(
        'https://a.example.com',
        'https://b.example.com',
      ),
      isTrue,
    );
    expect(
      AppInitializer.uploadChangesServer(
        'https://a.example.com/',
        'https://a.example.com',
      ),
      isFalse,
    );
  });

  testWidgets('AppRoot replaces the setup page when runApp swaps roots', (
    tester,
  ) async {
    await tester.pumpWidget(const MissingConfigRoot());
    expect(find.byType(MissingConfigPage), findsOneWidget);

    await tester.pumpWidget(const AppRoot());
    await tester.pump();
    expect(find.byType(MissingConfigPage), findsNothing);
    expect(find.byType(AuthGate), findsOneWidget);
  });

  testWidgets('a managed config sends the agent to the administrator', (
    tester,
  ) async {
    AppConfig.resetForTest();
    AppConfig.configPolicy = () => 'config.json';
    await AppConfig.load();
    addTearDown(AppConfig.resetForTest);

    await tester.pumpWidget(const MissingConfigRoot());
    expect(find.textContaining('full path'), findsOneWidget);
    expect(find.text('Please contact your administrator.'), findsOneWidget);
  });
}
