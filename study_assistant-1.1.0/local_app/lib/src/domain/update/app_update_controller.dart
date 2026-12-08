/// 应用双源更新领域控制器（Gitee + GitHub 检查、分片下载校验、忽略版本与系统安装拉起）。
///
/// 调用方必须遵守的不变量：
/// 1. 窄持久化端口：仅通过 `IgnoredUpdateVersionStore` 读写用户忽略的版本号，
///    严禁直接操作底层 `SharedPreferences` 或设备级其他围栏键。
/// 2. 原生验签后再安装：下载包必须经 Pigeon `ExternalLinksHostApi` 原生预检（包名、既有签名一致、
///    版本码递增、最低 SDK 与双 ABI 约束）后方可拉起系统安装器。
/// 3. 不可变视图与密封错误：通过 `AppUpdateViewSnapshot` 与 `AppUpdateError` 暴露状态，
///    冷启动仅查稳定清单，手动检查合并双源清单。
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_data/journal_data.dart';

import '../../app/app_version.dart';
import '../../services/app_update_service.dart';
import '../../services/external_link_service.dart';
import 'app_update_error.dart';
import 'app_update_view_snapshot.dart';

export 'app_update_error.dart';
export 'app_update_view_snapshot.dart';

/// Narrow persistence port for user-ignored app update versions so UI scopes
/// never expose full [DeviceSettingsAndFenceRepository] fence-write access.
abstract interface class IgnoredUpdateVersionStore {
  Future<String?> loadIgnoredUpdateVersion();

  Future<bool> saveIgnoredUpdateVersion(String version);
}

/// Pure in-memory [IgnoredUpdateVersionStore] used when [UpdateDialog] mounts
/// standalone in widget tests or demo flows without persistent preferences.
class InMemoryIgnoredUpdateVersionStore implements IgnoredUpdateVersionStore {
  InMemoryIgnoredUpdateVersionStore({String? initialIgnoredVersion})
    : _ignoredVersion = initialIgnoredVersion;

  String? _ignoredVersion;

  @override
  Future<String?> loadIgnoredUpdateVersion() async => _ignoredVersion;

  @override
  Future<bool> saveIgnoredUpdateVersion(String version) async {
    _ignoredVersion = version;
    return true;
  }
}

class _DeviceSettingsIgnoredUpdateVersionStore
    implements IgnoredUpdateVersionStore {
  const _DeviceSettingsIgnoredUpdateVersionStore(this._repository);

  final DeviceSettingsAndFenceRepository _repository;

  @override
  Future<String?> loadIgnoredUpdateVersion() =>
      _repository.loadIgnoredUpdateVersion();

  @override
  Future<bool> saveIgnoredUpdateVersion(String version) =>
      _repository.saveIgnoredUpdateVersion(version);
}

/// Domain controller owning dual-source release discovery, APK download &
/// verification, ignored-release persistence, and system installer handoff
/// (`C3.4`).
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({
    AppUpdateService? service,
    ExternalLinkService? links,
    DeviceSettingsAndFenceRepository? deviceSettingsRepository,
    IgnoredUpdateVersionStore? ignoredVersionStore,
  }) : service = service ?? AppUpdateService.withGiteeDefaults(),
       links = links ?? ExternalLinkService(),
       _ignoredVersionStore = _resolveIgnoredVersionStore(
         ignoredVersionStore: ignoredVersionStore,
         deviceSettingsRepository: deviceSettingsRepository,
       ) {
    syncNotifierOnly();
  }

  static IgnoredUpdateVersionStore _resolveIgnoredVersionStore({
    required IgnoredUpdateVersionStore? ignoredVersionStore,
    required DeviceSettingsAndFenceRepository? deviceSettingsRepository,
  }) {
    if (ignoredVersionStore != null) return ignoredVersionStore;
    if (deviceSettingsRepository != null) {
      return _DeviceSettingsIgnoredUpdateVersionStore(deviceSettingsRepository);
    }
    throw ArgumentError(
      'AppUpdateController requires an explicit ignoredVersionStore or '
      'deviceSettingsRepository (use createLocalAppUpdateController() for '
      'SharedPreferences persistence).',
    );
  }

  final AppUpdateService service;
  final ExternalLinkService links;
  final IgnoredUpdateVersionStore _ignoredVersionStore;
  UpdatePhase phase = UpdatePhase.idle;
  bool verificationFailed = false;
  UpdateCheckResult? result;
  String message = '正在检查更新…';
  String? downloadedPath;
  int receivedBytes = 0;
  int totalBytes = -1;
  double bytesPerSecond = 0;
  bool _dialogIsOpen = false;
  bool _hasShownDialog = false;
  AppUpdateError? _lastError;

  bool get dialogIsOpen => _dialogIsOpen;
  set dialogIsOpen(bool value) {
    if (_dialogIsOpen == value) return;
    _dialogIsOpen = value;
    syncNotifierOnly();
  }

  bool get hasShownDialog => _hasShownDialog;
  set hasShownDialog(bool value) {
    if (_hasShownDialog == value) return;
    _hasShownDialog = value;
    syncNotifierOnly();
  }

  late final ValueNotifier<AppUpdateViewSnapshot> _stateNotifier =
      ValueNotifier<AppUpdateViewSnapshot>(_buildSnapshot());

  ValueListenable<AppUpdateViewSnapshot> get stateListenable => _stateNotifier;
  AppUpdateViewSnapshot get state => _stateNotifier.value;
  AppUpdateError? get lastError => _lastError;
  String? get errorMessage =>
      _lastError == null ? null : DomainErrorMessages.describe(_lastError!);

  String get transferSummary {
    final received = (receivedBytes / 1048576).toStringAsFixed(1);
    final total = totalBytes > 0
        ? ' / ${(totalBytes / 1048576).toStringAsFixed(1)}'
        : '';
    final speed = bytesPerSecond > 0
        ? ' · ${(bytesPerSecond / 1048576).toStringAsFixed(2)} MB/s'
        : '';
    return '$received$total MB$speed';
  }

  CancelToken? _cancel;
  bool _disposed = false;
  bool _startupChecked = false;
  Future<void>? _startupRequest;
  bool _manualDuringStartup = false;
  String get _candidateKey => update?.versionName ?? '';

  /// Only cold starts check automatically. Manual checks deliberately bypass
  /// the ignored release, so the user can change their mind from Settings.
  Future<bool> checkOnStartup() async {
    if (_startupChecked || _disposed) return false;
    _startupChecked = true;
    // A manual check/download already owns the task; startup must not replace it.
    if (phase != UpdatePhase.idle) return false;
    _manualDuringStartup = false;
    final request = check(startup: true);
    _startupRequest = request;
    try {
      await request;
    } finally {
      _startupRequest = null;
    }
    if (_manualDuringStartup) return false;
    if (_disposed || update == null || phase != UpdatePhase.available) {
      return false;
    }
    try {
      final ignored =
          await _ignoredVersionStore.loadIgnoredUpdateVersion() ?? '';
      final candidate = _candidateKey;
      // Legacy builds included versionCode in the key even when GitHub tags
      // omitted it. Treat any build suffix for this display version as ignored.
      final isIgnored =
          ignored == candidate || ignored.startsWith('$candidate+');
      return !_disposed && !hasShownDialog && !isIgnored;
    } on Object {
      // A preference read failure must not prevent discovery of a new release.
      return !_disposed && !hasShownDialog;
    }
  }

  Future<bool> ignoreCurrentVersion() async {
    if (_disposed || update == null || busy) return false;
    final key = _candidateKey;
    try {
      if (await _ignoredVersionStore.saveIgnoredUpdateVersion(key)) {
        if (_lastError is AppUpdateIgnoreSaveFailedError) {
          _lastError = null;
          syncNotifierOnly();
        }
        return true;
      }
    } on Object {
      // Keep the prompt open so the user knows the preference was not saved.
    }
    if (!_disposed) {
      _lastError = const AppUpdateIgnoreSaveFailedError();
      message = DomainErrorMessages.describe(_lastError!);
      _emit();
    }
    return false;
  }

  AppUpdateInfo? get update => result?.update;
  bool get busy => <UpdatePhase>{
    UpdatePhase.checking,
    UpdatePhase.downloading,
    UpdatePhase.verifying,
    UpdatePhase.installing,
  }.contains(phase);
  bool get downloading =>
      phase == UpdatePhase.downloading || phase == UpdatePhase.verifying;
  double? get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0, 1) : null;
  bool get showBanner =>
      downloading ||
      phase == UpdatePhase.ready ||
      (phase == UpdatePhase.failed && update != null);

  AppUpdateViewSnapshot _buildSnapshot() => AppUpdateViewSnapshot(
    phase: phase,
    verificationFailed: verificationFailed,
    checkStatus: result?.status,
    candidate: update,
    message: message,
    downloadedPath: downloadedPath,
    receivedBytes: receivedBytes,
    totalBytes: totalBytes,
    bytesPerSecond: bytesPerSecond,
    dialogIsOpen: dialogIsOpen,
    hasShownDialog: hasShownDialog,
    error: _lastError,
  );

  void syncNotifierOnly() {
    if (_disposed) return;
    _stateNotifier.value = _buildSnapshot();
  }

  void _emit() {
    if (!_disposed) {
      syncNotifierOnly();
      notifyListeners();
    }
  }

  Future<void> check({bool startup = false}) async {
    // Honor a manual refresh even if the cold-start request is still running.
    // Wait for it to finish before taking ownership of the shared task.
    final pendingStartup = _startupRequest;
    if (!startup && pendingStartup != null) {
      _manualDuringStartup = true;
      await pendingStartup;
    }
    if (_disposed || busy || downloadedPath != null) return;
    phase = UpdatePhase.checking;
    message = '正在检查最新版本…';
    result = null;
    _lastError = null;
    _cancel = CancelToken();
    _emit();
    try {
      final checked = await (startup
          ? service.checkForStartup(
              currentVersionCode: AppVersion.code,
              cancelToken: _cancel,
            )
          : service.checkConfigured(
              currentVersionCode: AppVersion.code,
              cancelToken: _cancel,
            ));
      if (_disposed) return;
      result = checked;
      phase = checked.status == UpdateCheckStatus.available
          ? UpdatePhase.available
          : UpdatePhase.checked;
      _lastError = checked.status == UpdateCheckStatus.networkError
          ? const AppUpdateNetworkCheckError()
          : null;
      message = checked.message;
    } on Object {
      if (_disposed) return;
      phase = UpdatePhase.checked;
      result = const UpdateCheckResult(UpdateCheckStatus.networkError);
      _lastError = const AppUpdateNetworkCheckError();
      message = result!.message;
    }
    _emit();
  }

  Future<void> download() async {
    final candidate = update;
    if (_disposed || busy || candidate == null || downloadedPath != null) {
      return;
    }
    verificationFailed = false;
    _lastError = null;
    phase = UpdatePhase.downloading;
    receivedBytes = 0;
    bytesPerSecond = 0;
    totalBytes = candidate.apkSize ?? -1;
    message = '正在下载更新包';
    _cancel = CancelToken();
    final watch = Stopwatch()..start();
    var lastNotification = -100;
    var speedAt = 0, speedBytes = 0;
    _emit();
    File? file;
    try {
      file = await service.downloadApk(
        candidate,
        cancelToken: _cancel,
        onProgress: (received, total) {
          if (_disposed || _cancel!.isCancelled) return;
          receivedBytes = received;
          totalBytes = total;
          final elapsed = watch.elapsedMilliseconds;
          if (elapsed - speedAt >= 500) {
            bytesPerSecond =
                (received - speedBytes) * 1000 / (elapsed - speedAt);
            speedAt = elapsed;
            speedBytes = received;
          }
          if (watch.elapsedMilliseconds - lastNotification >= 100 ||
              received == total) {
            lastNotification = watch.elapsedMilliseconds;
            _emit();
          }
        },
      );
      if (_disposed || _cancel!.isCancelled) {
        if (await file.exists()) await file.delete();
        if (!_disposed) {
          phase = UpdatePhase.cancelled;
          message = '已取消下载，可重新开始';
          _emit();
        }
        return;
      }
      phase = UpdatePhase.verifying;
      message = '正在校验安装包身份…';
      _emit();
      await _inspect(file.path, candidate);
      if (_disposed) return;
      downloadedPath = file.path;
      phase = UpdatePhase.ready;
      message = '更新包已就绪，可以安装';
    } on Object catch (e) {
      if (file != null && await file.exists()) await file.delete();
      if (_disposed) return;
      final cancelled = _cancel?.isCancelled == true;
      verificationFailed =
          !cancelled &&
          (phase == UpdatePhase.verifying || e is ApkVerificationException);
      phase = cancelled ? UpdatePhase.cancelled : UpdatePhase.failed;
      if (cancelled) {
        _lastError = null;
        message = '已取消下载，可重新开始';
      } else {
        _lastError = AppUpdateError.fromTransferOrInstallException(
          e,
          fallback: '下载失败，请重试',
        );
        message = DomainErrorMessages.describe(_lastError!);
      }
    }
    _emit();
  }

  Future<void> _inspect(String path, AppUpdateInfo candidate) async {
    final info = await links.inspectApk(path);
    if (info['compatible'] != true) {
      throw StateError(info['reason']?.toString() ?? '安装包无法覆盖当前应用');
    }
    if ((candidate.applicationId != null &&
            info['applicationId'] != candidate.applicationId) ||
        (candidate.versionCode != null &&
            info['versionCode'] != candidate.versionCode) ||
        (info['versionName'] != null &&
            info['versionName'] != candidate.versionName)) {
      throw StateError('安装包身份与发布版本不符');
    }
  }

  Future<void> install() async {
    final path = downloadedPath;
    if (_disposed || busy || path == null || update == null) return;
    phase = UpdatePhase.installing;
    _lastError = null;
    message = '正在打开系统安装器…';
    _emit();
    try {
      await _inspect(path, update!);
    } on Object catch (e) {
      if (_disposed) return;
      downloadedPath = null;
      verificationFailed = true;
      phase = UpdatePhase.failed;
      _lastError = AppUpdateError.fromTransferOrInstallException(
        e,
        fallback: '安装包已失效',
        reverifyDuringInstall: true,
      );
      message = DomainErrorMessages.describe(_lastError!);
      try {
        final stale = File(path);
        if (await stale.exists()) await stale.delete();
      } on FileSystemException {
        // A reclaimed or locked cache file must not block a fresh download.
      }
      _emit();
      return;
    }
    try {
      if (_disposed) return;
      final opened = await links.installApk(path);
      if (_disposed) return;
      message = opened ? '已打开系统安装器，请确认安装；取消后仍可重试' : '请允许安装此来源的应用，返回后点击“安装更新”重试';
    } on Object catch (e) {
      if (_disposed) return;
      _lastError = AppUpdateError.fromTransferOrInstallException(
        e,
        fallback: '无法打开安装器，请重试',
      );
      message = DomainErrorMessages.describe(_lastError!);
    }
    phase = UpdatePhase.ready;
    _emit();
  }

  void cancelDownload() {
    // Once verification starts, allow it to finish rather than race a new download.
    if (phase == UpdatePhase.downloading) _cancel?.cancel('user cancelled');
  }

  void hideBanner() {
    if (!busy) {
      phase = UpdatePhase.available;
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel?.cancel('app disposed');
    _stateNotifier.dispose();
    super.dispose();
  }
}
