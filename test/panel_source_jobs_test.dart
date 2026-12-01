import 'dart:async';
import 'dart:convert';

import 'package:fls_for_android/features/panel_maintenance_view.dart';
import 'package:fls_for_android/models/panel_source_job.dart';
import 'package:fls_for_android/services/panel_api_client.dart';
import 'package:fls_for_android/services/panel_credential_store.dart';
import 'package:fls_for_android/services/panel_action_store.dart';
import 'package:fls_for_android/services/panel_maintenance_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'panel_maintenance_test.dart' show maintenanceInfo;
import 'panel_test_http.dart';
import 'panel_action_recovery_test.dart' show installationResponse;

Map<String, dynamic> sourceInfo() {
  final data = maintenanceInfo();
  data['capabilities']['source_refresh'] = true;
  data['capabilities']['source_update'] = true;
  (data['source']['commits'] as List).add({
    'sha': 'c' * 40,
    'date': '2026-11-28T12:00:00+00:00',
    'subject': 'Target source',
  });
  return data;
}

Map<String, dynamic> sourceJob({
  String? id,
  String action = 'refresh',
  String status = 'succeeded',
}) {
  final stages = [
    'accepted',
    if (status == 'succeeded') ...[
      if (action == 'update') ...[
        'checking',
        'fetching',
        'checking',
        'switching',
        'verified',
      ] else ...[
        'fetching',
        'refreshed',
      ],
      'succeeded',
    ],
    if (status == 'rejected') 'rejected',
  ];
  return {
    'request_id': id ?? 'a' * 32,
    'action': action,
    'expected_head': 'b' * 40,
    'target': action == 'update' ? 'c' * 40 : '',
    'after': status == 'succeeded'
        ? (action == 'update' ? 'c' * 40 : 'b' * 40)
        : '',
    'status': status,
    'error_code': const {'unknown', 'rejected'}.contains(status)
        ? 'source_interrupted'
        : '',
    'message': status == 'unknown' ? '原作业结果未知' : '',
    'created_at': 1700000000,
    'updated_at': 1700000000 + stages.length - 1,
    'owner_active': status == 'accepted',
    'resources_active': status == 'accepted',
    'runtime_applied': false,
    'events': [
      for (var i = 0; i < stages.length; i++)
        {'stage': stages[i], 'at': 1700000000 + i},
    ],
  };
}

Map<String, dynamic> sourceHistory([
  List<Map<String, dynamic>> items = const [],
]) => {
  'ok': true,
  'items': items,
  'total': items.length,
  'limit': 25,
  'offset': 0,
  'has_more': false,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const session = PanelSessionCredentials(
    cookie: 'fls_native_session=source',
    csrfToken: 'source-csrf',
  );
  PanelApiClient api(Future<http.Response> Function(http.Request) handler) =>
      PanelApiClient(
        baseUrl: 'https://panel.example/prefix',
        credentials: session,
        actionStore: const SharedPanelActionStore(),
        client: panelMockClient((request) async {
          if (request.url.path.endsWith('/installation')) {
            return installationResponse();
          }
          return handler(request);
        }),
      );

  Future<void> scrollTo(
    WidgetTester tester,
    Finder finder, [
    double delta = 200,
  ]) => tester.scrollUntilVisible(
    finder,
    delta,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('maintenance-list')),
          matching: find.byType(Scrollable),
        )
        .first,
  );

  Future<void> waitReady(WidgetTester tester) async {
    await pumpUntilFound(
      tester,
      find.byKey(const ValueKey('maintenance-list')),
    );
    await scrollTo(tester, find.text('刷新远程源码'));
    await pumpUntil(
      tester,
      () =>
          tester
              .widget<OutlinedButton>(
                find.ancestor(
                  of: find.text('刷新远程源码'),
                  matching: find.byType(OutlinedButton),
                ),
              )
              .onPressed !=
          null,
    );
  }

  test(
    'validates source results, stages, timestamps and all history bounds',
    () {
      expect(PanelSourceJob.fromJson(sourceJob()).active, isFalse);
      expect(
        PanelSourceJob.fromJson(sourceJob(status: 'unknown')).label,
        '结果未知',
      );
      final mutations = <void Function(Map<String, dynamic>)>[
        (row) => row['runtime_applied'] = true,
        (row) => row['after'] = 'c' * 40,
        (row) => row['request_id'] = '../id',
        (row) => row['owner_active'] = 1,
        (row) => row['created_at'] = -1,
        (row) => row['updated_at'] = 9007199254740991,
        (row) => row['events'] = [],
        (row) => row['events'][1]['stage'] = 'switching',
        (row) => row['events'][1]['at'] = 0,
        (row) => row['error_code'] = 'source_interrupted',
        (row) => row['message'] = 'private\ntext',
        (row) => row['target'] = 'HEAD',
      ];
      for (final mutate in mutations) {
        final row = sourceJob();
        mutate(row);
        expect(() => PanelSourceJob.fromJson(row), throwsFormatException);
      }
      expect(PanelSourceHistory.fromJson(sourceHistory()).items, isEmpty);
      for (final row in [
        sourceHistory()..['total'] = 1001,
        sourceHistory([sourceJob(), sourceJob()]),
        sourceHistory()..['has_more'] = true,
      ]) {
        expect(() => PanelSourceHistory.fromJson(row), throwsFormatException);
      }
    },
  );

  test(
    'retains ID before POST, binds full hashes and forbids a second submission',
    () async {
      var posts = 0;
      late PanelMaintenanceManager manager;
      final client = api((request) async {
        if (request.method == 'GET') {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        posts++;
        expect(request.headers['cookie'], session.cookie);
        expect(request.headers['x-csrf-token'], session.csrfToken);
        expect(request.headers['x-token'], isNull);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(
          manager.recovery.operations.single.requestId,
          body['request_id'],
        );
        expect(body, {
          'request_id': body['request_id'],
          'action': 'update',
          'expected_head': 'b' * 40,
          'target': 'c' * 40,
          'confirm': true,
        });
        return utf8Response(
          jsonEncode({
            'ok': true,
            'job': sourceJob(
              id: body['request_id'] as String,
              action: 'update',
            ),
          }),
          202,
        );
      });
      addTearDown(client.close);
      manager = PanelMaintenanceManager(client);
      await manager.fetchInfo();
      expect(() => manager.prepare(target: 'c' * 7), throwsStateError);
      final operation = manager.prepare(target: 'c' * 40);
      expect((await manager.submit(operation)).after, 'c' * 40);
      await expectLater(manager.submit(operation), throwsStateError);
      expect(posts, 1);
    },
  );

  test(
    'a lost POST response survives a manager replacement and only GET recovers it',
    () async {
      var posts = 0;
      String? id;
      final client = api((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        if (request.method == 'POST') {
          posts++;
          id =
              (jsonDecode(request.body) as Map<String, dynamic>)['request_id']
                  as String;
          throw const PanelApiException('response lost');
        }
        expect(request.method, 'GET');
        expect(request.url.path.endsWith('/$id'), isTrue);
        return utf8Response(
          jsonEncode({'ok': true, 'job': sourceJob(id: id, status: 'unknown')}),
          200,
        );
      });
      addTearDown(client.close);
      final manager = PanelMaintenanceManager(client);
      await manager.fetchInfo();
      final operation = manager.prepare();
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      final replacement = PanelMaintenanceManager(
        client,
        recovery: manager.recovery,
      );
      expect((await replacement.query(operation.requestId)).status, 'unknown');
      await expectLater(replacement.submit(operation), throwsStateError);
      expect(operation.result!.status, 'unknown');
      expect(posts, 1);
      expect(
        () => PanelMaintenanceManager(
          client,
          recovery: PanelSourceRecovery('https://other.example'),
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'late POST cannot overwrite a newer original request observation',
    () async {
      final pending = Completer<http.Response>();
      final client = api((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        if (request.method == 'POST') return pending.future;
        final id = request.url.path.split('/').last;
        return utf8Response(
          jsonEncode({'ok': true, 'job': sourceJob(id: id)}),
          200,
        );
      });
      addTearDown(client.close);
      final manager = PanelMaintenanceManager(client);
      await manager.fetchInfo();
      final operation = manager.prepare();
      final submitted = manager.submit(operation);
      await manager.query(operation.requestId);
      pending.complete(
        utf8Response(
          jsonEncode({
            'ok': true,
            'job': sourceJob(id: operation.requestId, status: 'accepted'),
          }),
          202,
        ),
      );
      await submitted;
      expect(operation.result!.status, 'succeeded');
    },
  );

  test(
    'wrong IDs and intents, malformed history and log never replace retained evidence',
    () async {
      var wrongIntent = false;
      final client = api((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        if (request.url.path.endsWith('/log')) {
          return utf8Response(
            jsonEncode({'ok': true, 'request_id': 'c' * 32}),
            200,
          );
        }
        if (request.url.query.isNotEmpty) {
          return utf8Response(
            jsonEncode(sourceHistory()..['offset'] = 25),
            200,
          );
        }
        final body = request.method == 'POST'
            ? jsonDecode(request.body) as Map<String, dynamic>
            : null;
        final id =
            body?['request_id'] as String? ?? request.url.path.split('/').last;
        return utf8Response(
          jsonEncode({
            'ok': true,
            'job': sourceJob(
              id: wrongIntent ? id : 'e' * 32,
              action: wrongIntent ? 'update' : 'refresh',
            ),
          }),
          200,
        );
      });
      addTearDown(client.close);
      final manager = PanelMaintenanceManager(client);
      await manager.fetchInfo();
      final operation = manager.prepare();
      await expectLater(
        manager.submit(operation),
        throwsA(isA<PanelApiException>()),
      );
      wrongIntent = true;
      await expectLater(
        manager.query(operation.requestId),
        throwsA(isA<PanelApiException>()),
      );
      await expectLater(manager.history(), throwsA(isA<PanelApiException>()));
      await expectLater(
        manager.log(operation.requestId),
        throwsA(isA<PanelApiException>()),
      );
      expect(operation.result, isNull);
    },
  );

  test('an older capability response cannot prepare writes', () async {
    final client = api(
      (_) async => utf8Response(jsonEncode(maintenanceInfo()), 200),
    );
    addTearDown(client.close);
    final manager = PanelMaintenanceManager(client);
    await manager.fetchInfo();
    expect(() => manager.prepare(), throwsStateError);
    expect(() => manager.prepare(target: 'b' * 40), throwsStateError);
    expect(manager.recovery.operations, isEmpty);
  });

  testWidgets(
    'confirms full target, switches once and shows persisted job stages',
    (tester) async {
      var posts = 0;
      String? id;
      final client = api((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        if (request.method == 'GET') {
          return utf8Response(jsonEncode(sourceHistory()), 200);
        }
        posts++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        id = body['request_id'] as String;
        expect(body['expected_head'], 'b' * 40);
        expect(body['target'], 'c' * 40);
        return utf8Response(
          jsonEncode({'ok': true, 'job': sourceJob(id: id, action: 'update')}),
          202,
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: PanelMaintenanceManager(client),
            onUnauthorized: (_) async {},
          ),
        ),
      );
      await waitReady(tester);
      final target = find.byKey(ValueKey('maintenance-history-${'c' * 40}'));
      await scrollTo(tester, target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('切换到此提交'), 150);
      await tester.tap(find.text('切换到此提交'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SelectableText, 'b' * 40), findsOneWidget);
      expect(find.widgetWithText(SelectableText, 'c' * 40), findsWidgets);
      expect(posts, 0);
      await tester.tap(find.text('确认'));
      await pumpUntil(tester, () => posts == 1);
      await waitReady(tester);
      final job = find.byKey(ValueKey('source-job-$id'));
      await scrollTo(tester, job, 250);
      await tester.tap(job);
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('源码已切换，当前运行版本需重启面板后生效'));
      expect(find.text('源码已切换，当前运行版本需重启面板后生效'), findsOneWidget);
      expect(posts, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final state in [AppLifecycleState.inactive, AppLifecycleState.paused]) {
    testWidgets(
      '320dp double text cancels a pending confirmation on ${state.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(() {
          if (tester.binding.lifecycleState == AppLifecycleState.paused) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
          }
          if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
          }
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        });
        var posts = 0;
        final client = api((request) async {
          if (request.method == 'POST') posts++;
          return utf8Response(
            jsonEncode(
              request.url.path.endsWith('/info')
                  ? sourceInfo()
                  : sourceHistory(),
            ),
            200,
          );
        });
        addTearDown(client.close);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: PanelMaintenanceView(
              manager: PanelMaintenanceManager(client),
              onUnauthorized: (_) async {},
            ),
          ),
        );
        await waitReady(tester);
        await scrollTo(tester, find.text('刷新远程源码'), 250);
        await tester.tap(find.text('刷新远程源码'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        final confirmation = ModalRoute.of(
          tester.element(find.byType(AlertDialog)),
        )!;
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pumpAndSettle();
        expect(confirmation.isActive, isFalse);
        if (state == AppLifecycleState.inactive) {
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('Service commit'), findsNothing);
        }
        expect(posts, 0);
        if (state == AppLifecycleState.paused) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await waitReady(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(posts, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'lost submission only queries its original ID after background and displays expiry cleanly',
    (tester) async {
      var posts = 0, queries = 0, expired = 0;
      final client = api((request) async {
        if (request.url.path.endsWith('/info')) {
          return utf8Response(jsonEncode(sourceInfo()), 200);
        }
        if (request.method == 'POST') {
          posts++;
          throw const PanelApiException('提交响应丢失');
        }
        if (request.url.query.isNotEmpty) {
          return utf8Response(jsonEncode(sourceHistory()), 200);
        }
        queries++;
        return utf8Response(jsonEncode({'ok': false, 'msg': 'expired'}), 401);
      });
      addTearDown(client.close);
      final manager = PanelMaintenanceManager(client);
      await tester.pumpWidget(
        MaterialApp(
          home: PanelMaintenanceView(
            manager: manager,
            onUnauthorized: (_) async {
              expired++;
            },
          ),
        ),
      );
      await waitReady(tester);
      await scrollTo(tester, find.text('刷新远程源码'));
      await tester.tap(find.text('刷新远程源码'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await pumpUntil(tester, () => posts == 1);
      await waitReady(tester);
      expect(manager.recovery.operations, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 3));
      expect(queries, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await waitReady(tester);
      await tester.pump(const Duration(seconds: 2));
      await pumpUntil(tester, () => expired == 1);
      expect(posts, 1);
      expect(queries, 1);
      expect(find.text('Service commit'), findsNothing);
      expect(find.text('面板会话已过期，请重新连接'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching panel dismisses target confirmation without sending either write',
    (tester) async {
      var posts = 0;
      final first = api((request) async {
        if (request.method == 'POST') posts++;
        return utf8Response(
          jsonEncode(
            request.url.path.endsWith('/info') ? sourceInfo() : sourceHistory(),
          ),
          200,
        );
      });
      final second = api((request) async {
        if (request.method == 'POST') posts++;
        return utf8Response(
          jsonEncode(maintenanceInfo(subject: 'Replacement panel')),
          200,
        );
      });
      addTearDown(first.close);
      addTearDown(second.close);
      final firstManager = PanelMaintenanceManager(first),
          secondManager = PanelMaintenanceManager(second);
      late StateSetter change;
      var replacement = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, update) {
              change = update;
              return PanelMaintenanceView(
                manager: replacement ? secondManager : firstManager,
                onUnauthorized: (_) async {},
              );
            },
          ),
        ),
      );
      await waitReady(tester);
      await scrollTo(tester, find.text('刷新远程源码'));
      await tester.tap(find.text('刷新远程源码'));
      await tester.pumpAndSettle();
      change(() => replacement = true);
      await pumpUntilFound(tester, find.text('Replacement panel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Replacement panel'), findsWidgets);
      expect(posts, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
