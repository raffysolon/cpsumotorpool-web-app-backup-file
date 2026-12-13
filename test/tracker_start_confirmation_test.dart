import 'dart:async';
import 'dart:convert';

import 'package:cpsumotorpooladmin/pages/Driver/pages/ScheduleTrip.dart';
import 'package:cpsumotorpooladmin/services/api_config.dart';
import 'package:cpsumotorpooladmin/widgets/tracker_start_confirmation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('Driver Web confirms scheduled starts once', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 900);
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({
      '${ApiConfig.storageNamespace}:auth_token': 'scheduled-fixture',
    });
    final trip = {
      'id': 42,
      'status': 'approved',
      'origin': 'San Carlos',
      'destination': 'Calatrava',
      'scheduled_departure': DateTime.now().toUtc().toIso8601String(),
    };
    final completion = Completer<http.Response>();
    var posts = 0;
    final start = find.widgetWithText(ElevatedButton, 'Start Trip');
    final confirm = find.widgetWithText(FilledButton, 'Confirm & Start Trip');
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: ScheduleTripPage()));
        await tester.pumpAndSettle();
        await tester.ensureVisible(start);
        await tester.tap(start);
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(posts, 0);

        await tester.tap(start);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pump();
        final submit = tester.widget<FilledButton>(confirm).onPressed!;
        submit();
        submit();
        await tester.pumpAndSettle();
        expect(posts, 1);
        await tester.tap(start);
        await tester.pumpAndSettle();
        expect(confirm, findsNothing);
        expect(posts, 1);
        completion.complete(http.Response('{}', 200));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      () => MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.path, '/api/trips/42/start');
          expect(request.body, isEmpty);
          posts++;
          return completion.future;
        }
        return http.Response(jsonEncode(posts == 0 ? [trip] : []), 200);
      }),
    );
  });

  testWidgets('confirmation fits a narrow viewport with enlarged text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 540);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmTrackerBeforeStart(
                context,
                isReturn: true,
                start: () async {},
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Start Return Trip'), findsOneWidget);
    expect(find.text('Confirm & Start Trip'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
