import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/domain/campus/campus_controller.dart';
import 'package:study_assistant_mobile/src/domain/update/app_update_controller.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/services/app_update_controller.dart'
    as legacy_update;
import 'package:study_assistant_mobile/src/services/app_update_service.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';

import '../../support/test_assembler.dart';

class _InMemoryCampusCredentials extends CampusCredentialStore {
  _InMemoryCampusCredentials(this._value);

  CampusCredentials? _value;
  int clearCalls = 0;

  @override
  Future<CampusCredentials?> read() async => _value;

  @override
  Future<void> save(CampusCredentials credentials) async {
    _value = credentials;
  }

  @override
  Future<void> clear() async {
    clearCalls++;
    _value = null;
  }
}

class _CapturedPayload implements CapturedCampusPayload {
  const _CapturedPayload(this.snapshot);

  final CampusLocalSnapshot? snapshot;
}

class _CountingCustomCampusCacheRepository implements CampusCacheRepository {
  _CountingCustomCampusCacheRepository(this._stored);

  CampusLocalSnapshot? _stored;
  int captureReads = 0;
  int fallbackSnapshotReads = 0;
  final List<CampusLocalSnapshot> savedSnapshots = <CampusLocalSnapshot>[];

  @override
  Future<CapturedCampusHeader> captureCampusHeader() async {
    captureReads++;
    final current = _stored;
    return (
      header: CampusBindingHeader(
        epoch: current?.epoch ?? 0,
        owner: current?.owner,
        unbindingPending: current?.unbindingPending ?? false,
        showSchedule: current?.showSchedule ?? true,
      ),
      payload: _CapturedPayload(current),
    );
  }

  @override
  CampusLocalSnapshot? decodeCapturedSnapshot(
    covariant _CapturedPayload payload,
  ) => payload.snapshot;

  @override
  Future<CampusBindingHeader> loadCampusHeader() async =>
      (await captureCampusHeader()).header;

  @override
  Future<CampusLocalSnapshot?> loadCampusLocalSnapshot() async {
    fallbackSnapshotReads++;
    return _stored;
  }

  @override
  Future<bool> saveCampusLocalSnapshot(CampusLocalSnapshot snapshot) async {
    _stored = snapshot;
    savedSnapshots.add(snapshot);
    return true;
  }
}

class _InMemoryDeviceSettings implements DeviceSettingsAndFenceRepository {
  String? ignoredVersion;
  bool failSaveIgnore = false;

  @override
  Future<String?> loadIgnoredUpdateVersion() async => ignoredVersion;

  @override
  Future<bool> saveIgnoredUpdateVersion(String version) async {
    if (failSaveIgnore) return false;
    ignoredVersion = version;
    return true;
  }

  @override
  Future<DisplayPreferences> loadDisplayPreferences() async =>
      const DisplayPreferences();

  @override
  Future<DisplayPreferencesSaveResult> saveDisplayPreferences(
    DisplayPreferences preferences,
  ) async => (rangeChanged: false, themeChanged: false);

  @override
  Future<LaunchVersionState> loadLaunchVersionState() async =>
      (versionCode: null, hasPersistedSyncReport: false);

  @override
  Future<void> saveLastLaunchedVersionCode(int versionCode) async {}

  @override
  Future<NotificationPrivacyFenceState> loadPrivacyState() async => (
    showDetails: true,
    verifiedHidden: false,
    privacyCleanupPending: false,
    pendingNativeCleanupAccounts: const <String>{},
  );

  @override
  Future<void> saveNotificationDetailsSetting({
    required bool showDetails,
    required bool verifiedHidden,
    String? account,
    Future<bool> Function()? canCommit,
  }) async {}

  @override
  Future<void> markPrivacyVerifiedHiddenIfDetailsDisabled() async {}

  @override
  Future<void> setPrivacyCleanupPending(bool pending) async {}

  @override
  Future<void> savePendingNativeCleanupAccounts(
    Set<String> accountHashes,
  ) async {}

  @override
  Future<bool> markLegacyScheduleCleanupDone() async => true;

  @override
  Future<({String? requestId, int? generation})>
  loadHistoryPurgeIntent() async => (requestId: null, generation: null);

  @override
  Future<void> saveHistoryPurgeIntent({
    required String requestId,
    required int generation,
  }) async {}

  @override
  Future<void> clearHistoryPurgeIntent() async {}
}

class _StubUpdateService extends AppUpdateService {
  UpdateCheckResult nextResult = const UpdateCheckResult(
    UpdateCheckStatus.available,
    update: AppUpdateInfo(
      versionName: '9.1.0',
      versionCode: 910,
      releaseUrl: 'https://example.org/r',
      apkName: 'app.apk',
      apkDownloadUrl: 'https://example.org/app.apk',
      releaseNotes: 'notes',
    ),
  );

  @override
  Future<UpdateCheckResult> checkForStartup({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => nextResult;

  @override
  Future<UpdateCheckResult> checkConfigured({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => nextResult;
}

void main() {
  group('CampusController domain isolation & opaque single-read header (C3.4)', () {
    test(
      'restores from custom CampusCacheRepository in a single capture read (zero second storage read), enforces unbind fence ordering, and deep-freezes CampusViewSnapshot',
      () async {
        const studentId = '20240001';
        final owner = AccountIdentity.hash(studentId);
        final callerDetails = <String, String>{'学分': '3.0'};
        final callerEntries = <CampusEntry>[
          CampusEntry(id: 'e-1', title: '高数期末', details: callerDetails),
        ];
        final cacheRepo = _CountingCustomCampusCacheRepository(
          CampusLocalSnapshot(
            epoch: 4,
            owner: owner,
            unbindingPending: false,
            showSchedule: true,
            datasets: <CampusSource, ({DateTime at, CampusDataset data})>{
              CampusSource.exams: (
                at: DateTime.utc(2026, 12, 8, 8),
                data: CampusDataset(entries: callerEntries),
              ),
            },
            corruptedSources: const <CampusSource>{CampusSource.grades},
          ),
        );
        final creds = _InMemoryCampusCredentials(
          const CampusCredentials(studentId: studentId, password: 'secret'),
        );
        final eventsCleared = <bool>[];
        final controller = CampusController(
          credentials: creds,
          cacheRepository: cacheRepo,
          writeNotifications: (events, {required clearVisible}) async {
            eventsCleared.add(clearVisible);
          },
          clock: () => DateTime.utc(2026, 12, 8, 10),
        );
        addTearDown(controller.dispose);

        await controller.restore();

        // Single storage capture read, zero fallback loadCampusLocalSnapshot read!
        expect(cacheRepo.captureReads, 1);
        expect(cacheRepo.fallbackSnapshotReads, 0);
        expect(controller.isBound, isTrue);
        expect(controller.campusBindingEpoch, 4);
        expect(
          controller.sourceError(CampusSource.grades),
          const CampusCorruptedSourceCacheError(),
        );
        expect(controller.error(CampusSource.grades), '本机缓存无法读取，请刷新');

        // Caller mutating its own input map/list does not affect published CampusViewSnapshot; mutating snapshot throws UnsupportedError.
        callerDetails['学分'] = '999';
        callerEntries.clear();
        final publishedExam = controller.state.datasets[CampusSource.exams]!;
        expect(publishedExam.entries.single.details['学分'], '3.0');
        expect(() => publishedExam.entries.clear(), throwsUnsupportedError);
        expect(
          () => publishedExam.entries.single.details.clear(),
          throwsUnsupportedError,
        );

        // Unbind fence order: saves pending fence (epoch 5, unbindingPending: true) BEFORE clearing credentials, then saves final cleared state (unbindingPending: false).
        await controller.unbind();
        expect(cacheRepo.savedSnapshots, hasLength(2));
        expect(cacheRepo.savedSnapshots.first.epoch, 5);
        expect(cacheRepo.savedSnapshots.first.unbindingPending, isTrue);
        expect(creds.clearCalls, 1);
        expect(eventsCleared, <bool>[true]);
        expect(cacheRepo.savedSnapshots.last.epoch, 5);
        expect(cacheRepo.savedSnapshots.last.unbindingPending, isFalse);
        expect(controller.isBound, isFalse);

        // Non-const CampusViewSnapshot structural equality & unmodifiable captcha bytes.
        final rawCaptcha = Uint8List.fromList(<int>[1, 2, 3]);
        final cA = CampusViewSnapshot(
          bindingEpoch: int.parse('5'),
          isBound: true,
          captcha: rawCaptcha,
          refreshingSources: <CampusSource>{
            CampusSource.exams,
            CampusSource.mooc,
          },
        );
        rawCaptcha[0] = 99;
        expect(cA.captcha, <int>[1, 2, 3]);
        expect(() => cA.captcha![0] = 7, throwsUnsupportedError);
        final cB = CampusViewSnapshot(
          bindingEpoch: 5,
          isBound: true,
          captcha: Uint8List.fromList(<int>[1, 2, 3]),
          refreshingSources: <CampusSource>{
            CampusSource.mooc,
            CampusSource.exams,
          },
        );
        expect(identical(cA, cB), isFalse);
        expect(cA, equals(cB));
        expect(cA.hashCode, equals(cB.hashCode));
      },
    );
  });

  group('AppUpdateController domain errors & snapshot immutability (C3.4)', () {
    test(
      'persists ignored release via injected DeviceSettingsAndFenceRepository, surfaces typed AppUpdateError messages, and freezes AppUpdateViewSnapshot',
      () async {
        final deviceRepo = _InMemoryDeviceSettings();
        final service = _StubUpdateService();
        final first = AppUpdateController(
          service: service,
          links: ExternalLinkService(),
          deviceSettingsRepository: deviceRepo,
        );

        expect(await first.checkOnStartup(), isTrue);
        deviceRepo.failSaveIgnore = true;
        expect(await first.ignoreCurrentVersion(), isFalse);
        expect(first.lastError, const AppUpdateIgnoreSaveFailedError());
        expect(first.message, '未能保存忽略设置，请重试或直接关闭');

        deviceRepo.failSaveIgnore = false;
        expect(await first.ignoreCurrentVersion(), isTrue);
        expect(first.lastError, isNull);
        first.dispose();

        final second = AppUpdateController(
          service: service,
          links: ExternalLinkService(),
          deviceSettingsRepository: deviceRepo,
        );
        addTearDown(second.dispose);
        expect(await second.checkOnStartup(), isFalse);

        // Sealed error formatting for timeouts and install reverification.
        expect(
          DomainErrorMessages.describe(
            AppUpdateError.fromTransferOrInstallException(
              DioException(
                requestOptions: RequestOptions(),
                type: DioExceptionType.connectionTimeout,
              ),
              fallback: '下载失败，请重试',
            ),
          ),
          '连接更新服务器超时，请检查网络后重试',
        );
        expect(
          DomainErrorMessages.describe(
            AppUpdateError.fromTransferOrInstallException(
              StateError('签名不匹配'),
              fallback: '安装包已失效',
              reverifyDuringInstall: true,
            ),
          ),
          '签名不匹配，请重新下载',
        );

        // Caller mutating backupApkUrls does not affect published AppUpdateViewSnapshot; mutating snapshot throws UnsupportedError.
        final callerBackups = <String>['https://mirror.example.org/a.apk'];
        final uA = AppUpdateViewSnapshot(
          phase: UpdatePhase.available,
          candidate: AppUpdateInfo(
            versionName: String.fromCharCodes('9.1.0'.codeUnits),
            releaseUrl: 'https://example.org/r',
            apkName: 'app.apk',
            apkDownloadUrl: 'https://example.org/app.apk',
            releaseNotes: 'notes',
            backupApkUrls: callerBackups,
          ),
        );
        callerBackups.clear();
        expect(uA.candidate!.backupApkUrls, <String>[
          'https://mirror.example.org/a.apk',
        ]);
        expect(
          () => uA.candidate!.backupApkUrls.add('bad'),
          throwsUnsupportedError,
        );

        final uB = AppUpdateViewSnapshot(
          phase: UpdatePhase.available,
          candidate: AppUpdateInfo(
            versionName: '9.1.0',
            releaseUrl: 'https://example.org/r',
            apkName: 'app.apk',
            apkDownloadUrl: 'https://example.org/app.apk',
            releaseNotes: 'notes',
            backupApkUrls: <String>['https://mirror.example.org/a.apk'],
          ),
        );
        expect(identical(uA, uB), isFalse);
        expect(uA, equals(uB));
        expect(uA.hashCode, equals(uB.hashCode));
      },
    );

    test(
      'transitional services/app_update_controller.dart persists ignored release across controller restart and keeps dialog state fresh in snapshot',
      () async {
        TestStorageSeeder.empty();
        final service = _StubUpdateService();
        final first = legacy_update.AppUpdateController(service: service);
        expect(await first.checkOnStartup(), isTrue);
        first.dialogIsOpen = true;
        first.hasShownDialog = true;
        expect(first.state.dialogIsOpen, isTrue);
        expect(first.state.hasShownDialog, isTrue);
        expect(await first.ignoreCurrentVersion(), isTrue);
        first.dialogIsOpen = false;
        expect(first.state.dialogIsOpen, isFalse);
        expect(first.state.hasShownDialog, isTrue);
        first.dispose();

        final restarted = legacy_update.AppUpdateController(service: service);
        addTearDown(restarted.dispose);
        expect(await restarted.checkOnStartup(), isFalse);
      },
    );
  });
}
