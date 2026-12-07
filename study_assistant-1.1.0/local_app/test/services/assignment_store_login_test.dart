import 'package:journal_core/journal_core.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'login keeps a specific platform refusal and leaves credentials unsaved',
    () async {
      final session = _MemorySessionStore();
      final store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: _RefusedLoginClient(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.loginChaoxing(
        account: 'synthetic',
        password: 'synthetic',
        agreementAccepted: true,
      );
      expect(store.isAuthenticated, isFalse);
      expect(store.error, '登录失败，请完成安全验证');
      expect(session.account, isNull);
      expect(session.password, isNull);
    },
  );

  for (final repositoryRollbackFails in [false, true]) {
    test('login commit failure preserves another recovery key '
        '(repository rollback fails: $repositoryRollbackFails)', () async {
      const unrelatedSlot = 'cloudSyncMasterKey_fixture_alternate';
      final unrelatedKey = Uint8List(32);
      final webCalls = <String>[];
      const web = MethodChannel('study_assistant/external_links');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(web, (call) async {
        webCalls.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(web, null));
      FlutterSecureStorage.setMockInitialValues({});
      final session = _FailingCredentialWrite();
      const secure = FlutterSecureStorage();
      await secure.write(key: unrelatedSlot, value: base64Encode(unrelatedKey));
      final store = AssignmentStore(
        sessionStore: session,
        repository: repositoryRollbackFails ? _FailingLoginRollback() : null,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: _LoginOnlyChaoxingClient(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.loginChaoxing(
        account: 'synthetic',
        password: 'fixture',
        agreementAccepted: true,
      );
      expect(store.isAuthenticated, isFalse);
      expect(store.account, isNull);
      expect(store.error, contains('合成凭据写入失败'));
      expect(await session.readChaoxingAccount(), isNull);
      expect(await session.readChaoxingPassword(), isNull);
      expect(await session.readChaoxingDisplayName(), isNull);
      expect(await session.readChaoxingAvatarUrl(), isNull);
      expect(webCalls, ['clearWebSession']);
      expect(
        await session.readCloudSyncMasterKey('fixture', alternate: true),
        unrelatedKey,
      );
    });
  }

  test('authentication returns while homework remains blocked', () async {
    final client = _BlockedClient();
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(),
      notificationService: _NoopNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store
        .loginChaoxing(
          account: 'student',
          password: 'p',
          agreementAccepted: true,
        )
        .timeout(const Duration(milliseconds: 500));
    expect(store.isAuthenticated, isTrue, reason: store.error);
    client.gate.complete([]);
    await store.syncAssignments();
  });
  test(
    'foreground sync publishes an in-memory preview until persistence ends',
    () async {
      final client = _PreviewSyncClient();
      final session = _MemorySessionStore()
        ..account = 'student'
        ..password = 'p';
      final store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final syncing = store.syncAssignments();
      await client.rowsPublished.future;
      expect(store.assignments, isEmpty);
      expect(store.homeDisplayAssignments, hasLength(2));
      expect(store.isHomeAssignmentPreviewOnly('cx:work:1:2:1'), isTrue);
      expect(store.isHomeDeadlinePending('cx:work:1:2:1'), isFalse);

      client.firstDetailPublished.complete();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(store.isHomeDeadlinePending('cx:work:1:2:2'), isTrue);
      expect(
        store.homeDisplayAssignments
            .singleWhere((item) => item.id == 'cx:work:1:2:1')
            .deadlineAt,
        isNotNull,
      );

      client.finishFetch.complete();
      await syncing;
      expect(store.homeSyncProgress, isNull);
      expect(store.isHomeAssignmentPreviewOnly('cx:work:1:2:1'), isFalse);
      expect(store.isHomeDeadlinePending('cx:work:1:2:2'), isFalse);
      expect(store.assignments, hasLength(2));
    },
  );
  test('preview catalog keeps completed history and the type union', () async {
    final client = _PreviewSyncClient();
    final session = _MemorySessionStore()
      ..account = 'student'
      ..password = 'p';
    final store = AssignmentStore(
      sessionStore: session,
      notificationService: _NoopNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
      manageBackgroundSchedule: false,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final submitted = Assignment(
      id: 'cx:work:1:2:9',
      courseName: '高等数学',
      title: '已提交作业',
      deadlineAt: DateTime.now().subtract(const Duration(days: 30)),
      requirementsText: '',
      status: 'submitted',
      completedAt: DateTime.now().subtract(const Duration(days: 30)),
      lastSyncedAt: DateTime.now(),
    );
    await store.repository.mergeAndSave([submitted], completeSync: false);
    await store.refreshAssignments();
    expect(
      store.homeCatalogAssignments.map((row) => row.id),
      contains(submitted.id),
    );

    Set<String> ids(AssignmentTypeFilter type) => AssignmentQuery.filterHome(
      store.homeCatalogAssignments,
      type: type,
      includeHistorical: true,
      now: DateTime.now(),
    ).map((row) => row.id).toSet();

    final syncing = store.syncAssignments();
    await client.rowsPublished.future;
    expect(
      store.homeDisplayAssignments.any((row) => row.id == submitted.id),
      isFalse,
    );
    var all = ids(AssignmentTypeFilter.all);
    expect(all, contains(submitted.id));
    expect(
      all,
      ids(AssignmentTypeFilter.homework).union(ids(AssignmentTypeFilter.exam)),
    );

    client.firstDetailPublished.complete();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    all = ids(AssignmentTypeFilter.all);
    expect(all, contains(submitted.id));
    expect(
      all,
      ids(AssignmentTypeFilter.homework).union(ids(AssignmentTypeFilter.exam)),
    );

    client.finishFetch.complete();
    await syncing;
    all = ids(AssignmentTypeFilter.all);
    expect(all, {submitted.id, 'cx:work:1:2:1', 'cx:work:1:2:2'});
    expect(
      all,
      ids(AssignmentTypeFilter.homework).union(ids(AssignmentTypeFilter.exam)),
    );
    expect(store.assignments, hasLength(3));
  });
  test(
    'failed journal save removes the preview and keeps old persisted data',
    () async {
      final client = _PreviewSyncClient();
      final session = _MemorySessionStore()
        ..account = 'student'
        ..password = 'p';
      final store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        repository: _FailingMergeRepository(),
        chaoxingClient: client,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final syncing = store.syncAssignments();
      await client.rowsPublished.future;
      expect(store.homeDisplayAssignments, hasLength(2));
      client.firstDetailPublished.complete();
      client.finishFetch.complete();
      await syncing;

      expect(store.homeSyncProgress, isNull);
      expect(store.homeDisplayAssignments, isEmpty);
      expect(store.assignments, isEmpty);
      expect(store.error, contains('disk full'));
      expect(store.syncReport.phase, SyncPhase.failed);
    },
  );
  test(
    'foreground preview respects the account course-follow filter',
    () async {
      SharedPreferences.setMockInitialValues({
        'unfollowed_courses': ['1:2'],
      });
      final client = _PreviewSyncClient();
      final session = _MemorySessionStore()
        ..account = 'student'
        ..password = 'p';
      final store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final syncing = store.syncAssignments();
      await client.rowsPublished.future;
      expect(store.homeDisplayAssignments, isEmpty);
      client.firstDetailPublished.complete();
      client.finishFetch.complete();
      await syncing;
    },
  );
  test(
    'foreground preview never revives a locally hidden assignment',
    () async {
      final session = _MemorySessionStore()
        ..account = 'student'
        ..password = 'p';
      final store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.repository.mergeAndSave([
        Assignment(
          id: 'cx:work:1:2:1',
          courseName: '高等数学',
          title: '已隐藏作业',
          deadlineAt: DateTime.now(),
          requirementsText: '',
          status: 'completed',
          completedAt: DateTime.now(),
          lastSyncedAt: DateTime.now(),
        ),
      ], completeSync: false);
      await store.refreshAssignments();
      expect(await store.hideAssignment('cx:work:1:2:1'), isTrue);
      expect(store.homeDisplayAssignments, isEmpty);

      final client = _PreviewSyncClient(firstStatus: 'returned');
      final previewStore = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        manageBackgroundSchedule: false,
      );
      addTearDown(previewStore.dispose);
      await previewStore.restoreSession();
      final syncing = previewStore.syncAssignments();
      await client.rowsPublished.future;
      expect(
        previewStore.homeDisplayAssignments.any(
          (item) => item.id == 'cx:work:1:2:1',
        ),
        isFalse,
      );
      client.firstDetailPublished.complete();
      client.finishFetch.complete();
      await syncing;
      expect(
        previewStore.homeDisplayAssignments.any(
          (item) => item.id == 'cx:work:1:2:1',
        ),
        isFalse,
      );
    },
  );
  test(
    'login marks session authenticated even when first assignment sync fails',
    () async {
      final store = AssignmentStore(
        sessionStore: _MemorySessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: _LoginOnlyChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.loginChaoxing(
        account: 'student',
        password: 'password',
        agreementAccepted: true,
      );

      expect(store.isAuthenticated, isTrue, reason: store.error);
      expect(store.account, 'student');
      expect(store.profileDisplayName, '李雷');
      expect(store.profileAvatarUrl, 'https://photo.chaoxing.com/p/998877_160');
      expect(await store.sessionStore.readChaoxingDisplayName(), '李雷');
      expect(
        await store.sessionStore.readChaoxingAvatarUrl(),
        'https://photo.chaoxing.com/p/998877_160',
      );
      await store.syncAssignments();
      expect(store.error, contains('同步'));
    },
  );

  for (final credentials in [
    {
      'shuniZuilingSchoolUserLocalId': 'old',
      'shuniZuilingPassword': 'old',
      'shuniZuilingSchoolCode': 's',
    },
    {
      'chaoxingAccount': 'student',
      'chaoxingPassword': 'p',
      'shuniZuilingSchoolUserLocalId': 'old',
    },
    {'chaoxingAccount': 'student', 'chaoxingPassword': 'p'},
  ]) {
    test(
      'restores account after upgrade from ${credentials.keys.join(",")}',
      () async {
        FlutterSecureStorage.setMockInitialValues({...credentials});
        final store = AssignmentStore(
          sessionStore: SecureSessionStore(),
          notificationService: _NoopNotificationService(),
          widgetSnapshotService: _NoopWidgetSnapshotService(),
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        expect(
          store.isAuthenticated,
          credentials.containsKey('chaoxingAccount'),
        );
        expect(store.account, credentials['chaoxingAccount']);
        expect(await const FlutterSecureStorage().readAll(), {
          if (store.isAuthenticated) 'chaoxingAccount': 'student',
          if (store.isAuthenticated) 'chaoxingPassword': 'p',
        });
      },
    );
  }

  test('refreshing Chaoxing session saves recovered profile data', () async {
    final sessionStore = _MemorySessionStore()
      ..account = 'student'
      ..password = 'password';
    final store = AssignmentStore(
      sessionStore: sessionStore,
      notificationService: _NoopNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: _RefreshingChaoxingClient(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await store.syncAssignments();

    expect(store.profileDisplayName, '郜小展');
    expect(await sessionStore.readChaoxingDisplayName(), '郜小展');
    expect(
      await sessionStore.readChaoxingAvatarUrl(),
      'https://photo.chaoxing.com/p/402733611_160',
    );
  });

  group('post-login sync', () {
    late AssignmentStore store;
    late _MemorySessionStore session;
    late List<String> courseReads;
    late List<String> detailReads;
    late Set<String> restoredIds;
    late int directoryStatus;
    late DateTime now;

    setUp(() {
      session = _MemorySessionStore();
      courseReads = [];
      detailReads = [];
      restoredIds = {};
      directoryStatus = 200;
      now = DateTime(2026, 11, 29, 12);
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final dynamic body;
              switch (request.uri.path) {
                case '/v11/loginregister':
                  body = {'status': true};
                case '/mycourse/backclazzdata':
                  restoredIds = store.assignments
                      .map((assignment) => assignment.id)
                      .toSet();
                  body = {
                    'courses': [
                      // Unknown term remains active even when these opaque flags
                      // look inactive. They are not reliable term evidence.
                      {
                        'courseId': '1',
                        'clazzId': '2',
                        'name': '未知学期',
                        'state': 0,
                        'isEnd': true,
                      },
                      {
                        'courseId': '3',
                        'clazzId': '4',
                        'name': '归档课程',
                        'folderName': '2024年秋',
                      },
                      {'courseId': '5', 'clazzId': '6', 'name': '学习通官方活动'},
                    ],
                  };
                case '/visit/stucoursemiddle':
                  courseReads.add(request.uri.queryParameters['courseid']!);
                  body = '<input id="workEnc" value="signed">';
                case '/mooc2/work/list':
                  final current =
                      request.uri.queryParameters['courseId'] == '1';
                  final id =
                      (session.account == 'synthetic-b' ? 10 : 0) +
                      (current ? 9 : 10);
                  final status = current ? '未提交' : '已提交';
                  body =
                      '<li onclick="goTask(this);" data="/work/task?workId=$id">'
                      '<p class="overHidden2 fl">合成作业</p><p class="status fl">$status</p></li>';
                case '/work/task':
                  final id = request.uri.queryParameters['workId']!;
                  detailReads.add(id);
                  body = id == '10' || id == '20'
                      ? '截止时间：2024-12-04 12:00'
                      : '截止时间：2026-12-04 12:00';
                default:
                  fail('unexpected endpoint ${request.uri.path}');
              }
              final status = request.uri.path == '/mycourse/backclazzdata'
                  ? directoryStatus
                  : 200;
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: status,
                  data: body,
                  headers: status == 302
                      ? Headers.fromMap({
                          'location': ['https://example.invalid/stale'],
                        })
                      : null,
                ),
              );
            },
          ),
        );
      store = AssignmentStore(
        sessionStore: session,
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: ChaoxingLocalClient(
          dio: dio,
          clock: () => now,
          enableClassroomTasks: false,
          enableExams: false,
        ),
        clock: () => now,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
    });

    Future<void> login(String account) async {
      courseReads.clear();
      detailReads.clear();
      final synced = Completer<void>();
      var sawRunning = false;
      void watchSync() {
        sawRunning = sawRunning || store.syncReport.phase == SyncPhase.running;
        if (sawRunning && !store.isLoading) {
          store.removeListener(watchSync);
          synced.complete();
        }
      }

      store.addListener(watchSync);
      await store.loginChaoxing(
        account: account,
        password: 'synthetic',
        agreementAccepted: true,
      );
      expect(store.isAuthenticated, isTrue, reason: store.error);
      expect(store.account, account);
      await synced.future;
      expect(store.syncReport.phase, SyncPhase.success, reason: store.error);
    }

    Future<void> expectFullSync(
      String currentWorkId,
      String archivedWorkId,
    ) async {
      expect(store.syncReport.syncScope, AssignmentSyncScope.all);
      expect(courseReads, unorderedEquals(['1', '3']));
      expect(detailReads, unorderedEquals([currentWorkId, archivedWorkId]));
      expect(store.syncReport.reusedWorkDetails, 0);
      expect(
        (await store.repository.loadJournal()).map((item) => item.id),
        unorderedEquals([
          'cx:work:1:2:$currentWorkId',
          'cx:work:3:4:$archivedWorkId',
        ]),
      );
    }

    test(
      'first login and login after logout scan all non-blocked courses',
      () async {
        await login('synthetic-b');
        await expectFullSync('19', '20');
        expect(
          (await store.repository.loadSyncWatermarks(
            'synthetic-b',
          )).courses.keys,
          unorderedEquals(['1:2', '3:4']),
        );

        await store.logout();
        expect(store.isAuthenticated, isFalse);
        await login('synthetic-b');
        await expectFullSync('19', '20');
      },
    );

    test(
      'same-account login without saved assignments scans all courses',
      () async {
        session.account = 'synthetic-a';
        session.password = 'synthetic';
        await store.restoreSession();
        expect(store.account, 'synthetic-a');
        expect(store.assignments, isEmpty);

        await login('synthetic-a');
        await expectFullSync('9', '10');
      },
    );

    test(
      'switching from A back to cached B rescans all courses and details',
      () async {
        await login('synthetic-b');
        await login('synthetic-a');

        await login('synthetic-b');
        expect(restoredIds, contains('cx:work:1:2:19'));
        expect(restoredIds, isNot(contains('cx:work:1:2:9')));
        await expectFullSync('19', '20');
      },
    );

    test(
      'cached re-login, daytime and quick refresh reuse details; deep check revalidates',
      () async {
        await login('synthetic-a');
        now = now.add(const Duration(minutes: 15));
        await login('synthetic-a');
        expect(store.syncReport.syncScope, AssignmentSyncScope.current);
        expect(courseReads, everyElement('1'));
        expect(detailReads, isEmpty);
        expect(store.syncReport.reusedWorkDetails, 1);

        await store.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.foregroundDue,
        );
        expect(detailReads, isEmpty);
        expect(store.syncReport.reusedWorkDetails, 1);

        await store.syncAssignments();
        expect(store.syncReport.syncScope, AssignmentSyncScope.current);
        expect(courseReads, everyElement('1'));
        expect(detailReads, isEmpty);
        expect(store.syncReport.reusedWorkDetails, 1);

        await store.syncDeepCheck();
        expect(detailReads, ['9']);
        expect(store.syncReport.reusedWorkDetails, 0);

        final savedIds = (await store.repository.loadJournal())
            .map((item) => item.id)
            .toList();
        directoryStatus = 302;
        await store.syncDeepCheck();
        expect(store.syncReport.phase, SyncPhase.failed);
        expect(store.syncReport.issues.single.httpStatus, 302);
        expect(store.syncReport.courseListShape?.isRedirect, isTrue);
        expect(
          (await store.repository.loadJournal()).map((item) => item.id),
          savedIds,
        );
      },
    );
  });

  test(
    'login and quick refresh skip task-engine probing while deep check keeps it',
    () async {
      final client = _LoginProbeClient();
      final store = AssignmentStore(
        sessionStore: _MemorySessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
      );
      addTearDown(store.dispose);

      await store.loginChaoxing(
        account: 'student',
        password: 'password',
        agreementAccepted: true,
      );
      await pumpEventQueue();
      expect(client.lastEnableTaskEngineProbe, isFalse);

      await store.syncAssignments();
      expect(client.lastEnableTaskEngineProbe, isFalse);

      await store.syncDeepCheck();
      expect(client.lastEnableTaskEngineProbe, isTrue);
    },
  );
}

class _LoginOnlyChaoxingClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(
      success: true,
      displayName: '李雷',
      avatarUrl: 'https://photo.chaoxing.com/p/998877_160',
    );
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    throw StateError('同步失败');
  }
}

class _FailingCredentialWrite extends SecureSessionStore {
  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    await super.saveChaoxingAccount(
      account: account,
      password: password,
      displayName: displayName,
      avatarUrl: avatarUrl,
    );
    throw StateError('合成凭据写入失败');
  }
}

class _FailingLoginRollback extends LocalAssignmentRepository {
  @override
  Future<void> clear() async => throw StateError('合成账号仓库清理失败');
}

class _RefreshingChaoxingClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(
      success: true,
      displayName: '郜小展',
      avatarUrl: 'https://photo.chaoxing.com/p/402733611_160',
    );
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    return [
      Assignment(
        id: 'cx:1',
        courseName: '高等数学',
        title: '习题作业',
        deadlineAt: DateTime.now().add(const Duration(days: 1)),
        requirementsText: '完成后提交',
        status: 'pending',
        lastSyncedAt: DateTime.now(),
      ),
    ];
  }
}

class _LoginProbeClient extends ChaoxingLocalClient {
  bool? lastEnableTaskEngineProbe;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    lastEnableTaskEngineProbe = enableTaskEngineProbe;
    return const [];
  }
}

class _RefusedLoginClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async =>
      const ChaoxingLoginResult(success: false, message: '登录失败，请完成安全验证');
}

class _MemorySessionStore extends SecureSessionStore {
  String? account;
  String? password;
  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    this.password = password;
    chaoxingDisplayName = displayName;
    chaoxingAvatarUrl = avatarUrl;
  }

  @override
  Future<String?> readChaoxingAccount() async => account;

  String? chaoxingDisplayName;
  String? chaoxingAvatarUrl;

  @override
  Future<String?> readChaoxingDisplayName() async => chaoxingDisplayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => chaoxingAvatarUrl;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<void> clear() async {
    account = null;
    password = null;
    chaoxingDisplayName = null;
    chaoxingAvatarUrl = null;
  }
}

class _NoopNotificationService extends LocalNotificationService {
  @override
  Future<void> cancelPrivateSchedules() async {}
  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> items,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}
}

class _NoopWidgetSnapshotService extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

class _BlockedClient extends _LoginOnlyChaoxingClient {
  final gate = Completer<List<Assignment>>();
  @override
  bool get needsSessionInitialization => false;
  @override
  Future<List<Assignment>> fetchAssignments() => gate.future;
}

class _PreviewSyncClient extends ChaoxingLocalClient {
  _PreviewSyncClient({this.firstStatus = 'pending'});

  final rowsPublished = Completer<void>();
  final firstDetailPublished = Completer<void>();
  final finishFetch = Completer<void>();
  final String firstStatus;

  @override
  bool get needsSessionInitialization => false;

  Assignment _row(
    String id, {
    DateTime? deadline,
    String status = 'pending',
  }) => Assignment(
    id: 'cx:work:1:2:$id',
    courseName: '高等数学',
    title: '作业 $id',
    deadlineAt: deadline,
    deadlineTrusted: deadline != null,
    requirementsText: '',
    status: status,
    submitUrl:
        'https://mooc1.chaoxing.com/work/task?workId=$id&courseId=1&classId=2',
    lastSyncedAt: DateTime.now(),
  );

  @override
  Future<List<Assignment>> fetchAssignments() async {
    final first = _row('1', status: firstStatus);
    final second = _row('2');
    onProgress?.call(
      AssignmentSyncProgress(
        stage: AssignmentSyncStage.courses,
        assignments: const [],
        pendingDetailIds: const {},
        resolvedCount: 0,
        attemptedCount: 0,
      ),
    );
    onProgress?.call(
      AssignmentSyncProgress(
        stage: AssignmentSyncStage.workLists,
        assignments: [first, second],
        pendingDetailIds: const {},
        resolvedCount: 0,
        attemptedCount: 0,
      ),
    );
    rowsPublished.complete();
    await firstDetailPublished.future;
    final trustedFirst = first.copyWith(
      deadlineAt: DateTime.now().add(const Duration(days: 2)),
      deadlineTrusted: true,
    );
    onProgress?.call(
      AssignmentSyncProgress(
        stage: AssignmentSyncStage.details,
        assignments: [trustedFirst, second],
        pendingDetailIds: {second.id},
        resolvedCount: 1,
        attemptedCount: 1,
      ),
    );
    await finishFetch.future;
    final trustedSecond = second.copyWith(
      deadlineAt: DateTime.now().add(const Duration(days: 3)),
      deadlineTrusted: true,
    );
    onProgress?.call(
      AssignmentSyncProgress(
        stage: AssignmentSyncStage.details,
        assignments: [trustedFirst, trustedSecond],
        pendingDetailIds: const {},
        resolvedCount: 2,
        attemptedCount: 2,
      ),
    );
    succeededCourses = 1;
    return [trustedFirst, trustedSecond];
  }
}

class _FailingMergeRepository extends LocalAssignmentRepository {
  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) {
    throw StateError('disk full');
  }
}
