// ignore_for_file: implementation_imports
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cpsumotorpooladmin/widgets/app_notification.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_fonts/src/google_fonts_base.dart' as fonts;
import 'package:cpsumotorpooladmin/main.dart';
import 'package:cpsumotorpooladmin/services/api_config.dart';
import 'package:cpsumotorpooladmin/pages/feautures/auth/Login.dart';
import 'package:cpsumotorpooladmin/widgets/active_vehicles_map.dart';

class _TestFontManifest implements AssetManifest {
  @override
  List<String> listAssets() => [
    'test/fonts/Play-Regular.ttf',
    'test/fonts/Play-Bold.ttf',
  ];
  @override
  List<AssetMetadata>? getAssetVariants(String key) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final textFont = FontLoader('Play')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File('test/fonts/Play-Regular.ttf').readAsBytesSync(),
          ),
        ),
      );
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await Future.wait([textFont.load(), icons.load()]);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      '${ApiConfig.storageNamespace}:last_activity': DateTime.now()
          .millisecondsSinceEpoch
          .toString(),
      '${ApiConfig.storageNamespace}:auth_token': 'test-only',
      '${ApiConfig.storageNamespace}:name': 'Admin User',
    });
    GoogleFonts.config.allowRuntimeFetching = false;
    fonts.assetManifest = _TestFontManifest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final path = const StringCodec().decodeMessage(message)!;
          final file = File(
            path.startsWith('test/fonts/')
                ? path
                : 'build/unit_test_assets/$path',
          );
          if (!file.existsSync()) return null;
          return ByteData.sublistView(file.readAsBytesSync());
        });
  });

  testWidgets('unauthenticated app opens login without exposing fleet data', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      '${ApiConfig.storageNamespace}:last_activity': DateTime.now()
          .millisecondsSinceEpoch
          .toString(),
    });
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'CPSU MotorPool',
    );
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(ActiveVehiclesMap), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('web driver login opens the dashboard directly', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MyApp());
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          'driver@example.test',
        );
        await tester.enterText(
          find.byType(TextField).last,
          'Fixture-password123!',
        );
        final login = find.widgetWithText(ElevatedButton, 'Log in');
        await tester.ensureVisible(login);
        await tester.tap(login);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(find.text('My Trips'), findsOneWidget);
        expect(find.byTooltip('Offline Trips'), findsNothing);
        expect(find.text('Unlock offline trips'), findsNothing);
        AppNotification.dismiss();
        expect(tester.takeException(), isNull);
        await tester.runAsync(() => GoogleFonts.pendingFonts());
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/login')) {
          return http.Response(
            '{"token":"driver-fixture","role":"driver","name":"Driver Fixture"}',
            200,
          );
        }
        if (request.url.path.endsWith('/user')) {
          return http.Response(
            '{"role":"driver","name":"Driver Fixture","email":"driver@example.test"}',
            200,
          );
        }
        return http.Response('{"data":[],"unread_count":0}', 200);
      }),
    );
  });
  testWidgets('wide login fits in a short desktop viewport', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1158, 584);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    await tester.pumpAndSettle();

    final login = find.widgetWithText(ElevatedButton, 'Log in');
    expect(login.hitTestable(), findsOneWidget);
    expect(find.text('Unlock offline trips'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  for (final role in ['admin', 'driver']) {
    testWidgets('$role returns to Login when reset revokes session', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        '${ApiConfig.storageNamespace}:last_activity': DateTime.now()
            .millisecondsSinceEpoch
            .toString(),
        '${ApiConfig.storageNamespace}:auth_token': '$role-session',
        '${ApiConfig.storageNamespace}:role': role,
      });
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/login';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      var revoked = false;
      await http.runWithClient(
        () async {
          await tester.pumpWidget(const MyApp());
          await tester.pumpAndSettle();
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator),
          );
          navigator.pushNamedAndRemoveUntil(
            role == 'admin' ? '/settings' : '/driver-settings',
            (_) => false,
          );
          await tester.pumpAndSettle();
          expect(find.byType(LoginPage), findsNothing);
          revoked = true;
          await tester.pump(const Duration(seconds: 30));
          await tester.pumpAndSettle();
          expect(find.byType(LoginPage), findsOneWidget);
          AppNotification.dismiss();
          await tester.runAsync(() => GoogleFonts.pendingFonts());
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/user')) {
            return revoked
                ? http.Response('{}', 401)
                : http.Response(
                    '{"role":"$role","name":"Test","email":"test@example.com"}',
                    200,
                  );
          }
          return http.Response('{"data":[],"unread_count":0}', 200);
        }),
      );
    });
  }
}
