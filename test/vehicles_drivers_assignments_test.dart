// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:io';

import 'package:cpsumotorpooladmin/pages/Admin/pages/VehiclesDrivers.dart';
import 'package:cpsumotorpooladmin/services/api_config.dart';
import 'package:cpsumotorpooladmin/services/coordinator_assignment_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_fonts/src/google_fonts_base.dart' as fonts;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const vehicles = [
  {'id': 7, 'name': 'Honda Civic', 'plate_no': 'ABC 1234'},
  {'id': 8, 'name': 'Toyota Hiace', 'plate_no': 'DEF 4567'},
  {'id': 9, 'name': 'Isuzu Traviz', 'plate_no': 'GHI 8901'},
];

const drivers = [
  {
    'id': 11,
    'name': 'Alex Reyes',
    'email': 'alex@example.test',
    'contact_number': '09170000001',
  },
  {
    'id': 12,
    'name': 'Jamie Cruz',
    'email': 'jamie@example.test',
    'contact_number': '09170000002',
  },
  {
    'id': 13,
    'name': 'Sam Santos',
    'email': 'sam@example.test',
    'contact_number': '09170000003',
  },
];

Map<String, dynamic> assignment(
  int vehicle,
  int driver, {
  String campus = 'San Carlos',
  String coordinator = 'Casey Santos',
}) => {
  'vehicle_id': vehicles[vehicle]['id'],
  'driver_id': drivers[driver]['id'],
  'vehicle': vehicles[vehicle],
  'driver': drivers[driver],
  'campus_name': campus,
  'coordinator_name': coordinator,
};

http.Response jsonResponse(Object? data, [int status = 200]) =>
    http.Response(jsonEncode(data), status);

http.Response fleetResponse(http.Request request) =>
    switch (request.url.pathSegments.last) {
      'drivers' => jsonResponse({'data': drivers, 'last_page': 1}),
      'vehicles' => jsonResponse({'data': vehicles, 'last_page': 1}),
      'notifications' => jsonResponse([]),
      'trips' => jsonResponse({'data': []}),
      _ => jsonResponse({}),
    };

class _FontManifest implements AssetManifest {
  @override
  List<String> listAssets() => [
    'test/fonts/Play-Regular.ttf',
    'test/fonts/Play-Bold.ttf',
  ];

  @override
  List<AssetMetadata>? getAssetVariants(String key) => null;
}

int _fixtureSession = 0;

Future<void> loadAssignmentFixtureFonts() async {
  final text = FontLoader('Play')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('test/fonts/Play-Regular.ttf').readAsBytesSync(),
        ),
      ),
    )
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('test/fonts/Play-Bold.ttf').readAsBytesSync(),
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
  await Future.wait([text.load(), icons.load()]);
}

void setupAssignmentFixtures() {
  GoogleFonts.config.allowRuntimeFetching = false;
  fonts.assetManifest = _FontManifest();
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({
    '${ApiConfig.storageNamespace}:auth_token':
        'assignment-fixture-${++_fixtureSession}',
    '${ApiConfig.storageNamespace}:account_email': 'admin@example.test',
    '${ApiConfig.storageNamespace}:name': 'Admin User',
  });
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (message) async {
        final path = const StringCodec().decodeMessage(message)!;
        final file = File(
          path.startsWith('test/fonts/')
              ? path
              : 'build/unit_test_assets/$path',
        );
        return file.existsSync()
            ? ByteData.sublistView(file.readAsBytesSync())
            : null;
      });
}

void setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAssignmentFixtureFonts);
  setUp(setupAssignmentFixtures);

  testWidgets(
    'both tabs share a single assignment read and show every distinct link',
    (tester) async {
      setViewport(tester, const Size(1420, 850));
      var assignmentReads = 0;
      final records = [
        assignment(0, 0),
        assignment(0, 0),
        assignment(0, 1, campus: 'Kabankalan', coordinator: 'Morgan Lee'),
        assignment(1, 0, campus: 'Victorias', coordinator: 'Taylor Lim'),
        {
          'vehicle_id': 8,
          'driver_id': null,
          'campus_name': 'Hinigaran',
          'coordinator_name': 'Jordan Tan',
        },
      ];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(home: VehiclesDriversPage()),
          );
          await tester.pumpAndSettle();
          expect(find.text('ASSIGNMENT'), findsOneWidget);
          expect(find.text('STATUS'), findsNothing);
          expect(find.text('Assigned'), findsNWidgets(2));
          expect(find.text('Unassigned'), findsOneWidget);
          expect(find.text('San Carlos · Casey Santos'), findsOneWidget);
          expect(find.text('Kabankalan · Morgan Lee'), findsOneWidget);
          expect(find.text('Jamie Cruz'), findsOneWidget);
          expect(find.text('No driver assigned'), findsOneWidget);
          expect(find.text('Hinigaran · Jordan Tan'), findsOneWidget);

          await tester.tap(find.text('Drivers'));
          await tester.pumpAndSettle();
          expect(find.text('ASSIGNMENT'), findsOneWidget);
          expect(find.text('STATUS'), findsNothing);
          expect(find.text('Honda Civic · ABC 1234'), findsNWidgets(2));
          expect(find.text('Toyota Hiace · DEF 4567'), findsOneWidget);
          expect(find.text('Victorias · Taylor Lim'), findsOneWidget);
          expect(find.text('San Carlos · Casey Santos'), findsOneWidget);
          expect(find.text('Unassigned'), findsOneWidget);
          expect(assignmentReads, 1);
          expect(tester.takeException(), isNull);
          await tester.runAsync(() => GoogleFonts.pendingFonts());
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/coordinator-assignments')) {
            assignmentReads++;
            return jsonResponse(records);
          }
          return fleetResponse(request);
        }),
      );
    },
  );

  testWidgets('assignment errors never appear as Unassigned on either tab', (
    tester,
  ) async {
    setViewport(tester, const Size(1420, 850));
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: VehiclesDriversPage()));
        await tester.pumpAndSettle();
        expect(find.text('Loading…'), findsNWidgets(3));
        expect(find.text('Unassigned'), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text('Unavailable'), findsNWidgets(3));
        expect(find.text('Unassigned'), findsNothing);
        await tester.tap(find.text('Drivers'));
        await tester.pumpAndSettle();
        expect(find.text('Unavailable'), findsNWidgets(3));
        expect(find.text('Unassigned'), findsNothing);
        await tester.runAsync(() => GoogleFonts.pendingFonts());
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        if (request.url.path.endsWith('/coordinator-assignments')) {
          return Future.delayed(
            const Duration(seconds: 2),
            () => jsonResponse({'message': 'Unavailable'}, 503),
          );
        }
        return fleetResponse(request);
      }),
    );
  });

  testWidgets(
    'create, reassign and delete refresh both tabs even during an older read',
    (tester) async {
      setViewport(tester, const Size(1420, 850));
      var readCount = 0;
      var current = <Map<String, dynamic>>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(home: VehiclesDriversPage()),
          );
          await tester.pumpAndSettle();
          expect(readCount, 1);
          await CoordinatorAssignmentService.createAssignment(
            campusName: 'San Carlos',
            coordinatorName: 'Casey Santos',
            driverId: 11,
            vehicleId: 7,
          );
          await tester.pump();
          expect(find.text('Unassigned'), findsNothing);
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          expect(readCount, 2);
          expect(find.text('Alex Reyes'), findsOneWidget);
          expect(find.text('Assigned'), findsOneWidget);

          await CoordinatorAssignmentService.updateAssignment(
            1,
            campusName: 'Kabankalan',
            coordinatorName: 'Morgan Lee',
            driverId: 12,
            vehicleId: 8,
          );
          await tester.pumpAndSettle();
          expect(find.text('Alex Reyes'), findsNothing);
          expect(find.text('Jamie Cruz'), findsOneWidget);
          await tester.tap(find.text('Drivers'));
          await tester.pumpAndSettle();
          expect(find.text('Toyota Hiace · DEF 4567'), findsOneWidget);
          expect(find.text('Honda Civic · ABC 1234'), findsNothing);

          await CoordinatorAssignmentService.deleteAssignment(1);
          await tester.pumpAndSettle();
          expect(find.text('Unassigned'), findsNWidgets(3));
          await tester.tap(find.text('Vehicles'));
          await tester.pumpAndSettle();
          expect(find.text('Unassigned'), findsNWidgets(3));
          expect(readCount, 4);
          await tester.runAsync(() => GoogleFonts.pendingFonts());
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          if (!request.url.path.contains('/coordinator-assignments'))
            return fleetResponse(request);
          switch (request.method) {
            case 'GET':
              if (++readCount == 1) {
                return Future.delayed(
                  const Duration(seconds: 2),
                  () => jsonResponse([]),
                );
              }
              return jsonResponse(current);
            case 'POST':
              current = [assignment(0, 0)];
              return jsonResponse({'message': 'Assignment created'}, 201);
            case 'PUT':
              current = [
                assignment(
                  1,
                  1,
                  campus: 'Kabankalan',
                  coordinator: 'Morgan Lee',
                ),
              ];
              return jsonResponse({'message': 'Assignment updated'});
            case 'DELETE':
              current = [];
              return jsonResponse({'message': 'Assignment deleted'});
          }
          throw StateError('Unexpected request method.');
        }),
      );
    },
  );

  testWidgets('assignment columns can be reached on a narrow viewport', (
    tester,
  ) async {
    setViewport(tester, const Size(360, 800));
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: VehiclesDriversPage()));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Alex Reyes'));
        await tester.pumpAndSettle();
        expect(find.text('Alex Reyes').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Drivers'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Honda Civic · ABC 1234'));
        await tester.pumpAndSettle();
        expect(
          find.text('Honda Civic · ABC 1234').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.runAsync(() => GoogleFonts.pendingFonts());
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        return request.url.path.endsWith('/coordinator-assignments')
            ? jsonResponse([assignment(0, 0)])
            : fleetResponse(request);
      }),
    );
  });
}
