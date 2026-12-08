/// 长沙理工大学（CSUST）校园服务领域控制器（独立校园绑定、分源刷新与解绑围栏）。
///
/// 调用方必须遵守的不变量：
/// 1. 校园绑定代次隔离：与学习通账号完全独立，各子源（课表/考试/物理实验/校内网课/电费等）
///    分源写入前必须校验校园绑定代次，丢弃解绑或换绑后的迟到响应。
/// 2. 崩溃安全解绑围栏：解绑先持久化清理标记与新代次，再清除 Android Keystore 校园凭据、
///    本地缓存与校园通知；若中途崩溃，下次冷启动必须继续完成清理。
/// 3. 不可变快照与密封错误：页面仅订阅 `CampusViewSnapshot`，错误统一归口 `CampusError`。
library;

import 'dart:async';

import 'package:campus_client/campus_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../platform/campus_credential_store.dart';
import 'campus_error.dart';
import 'campus_view_snapshot.dart';

export 'campus_error.dart';
export 'campus_view_snapshot.dart';

typedef CampusNotificationWriter =
    Future<void> Function(
      List<CampusEntry> events, {
      required bool clearVisible,
    });

/// Domain controller owning CSUST campus binding, per-source refreshes,
/// grade-detail cache, schedule notification projection, and crash-safe
/// unbinding fence (`C3.4`).
class CampusController extends ChangeNotifier {
  CampusController({
    CampusCredentialStore credentials = const CampusCredentialStore(),
    required CampusCacheRepository cacheRepository,
    CampusHttp Function()? createHttp,
    CampusNotificationWriter? writeNotifications,
    DateTime Function()? clock,
  }) : _credentialStore = credentials,
       _cacheRepository = cacheRepository,
       _createHttp = createHttp ?? CampusHttp.new,
       _writeNotifications = writeNotifications,
       _clock = clock ?? DateTime.now {
    syncNotifierOnly();
  }

  static const List<CampusSource> _timely = <CampusSource>[
    CampusSource.exams,
    CampusSource.physics,
    CampusSource.mooc,
  ];
  final CampusCredentialStore _credentialStore;
  final CampusCacheRepository _cacheRepository;
  final CampusHttp Function() _createHttp;
  final CampusNotificationWriter? _writeNotifications;
  final DateTime Function() _clock;
  CampusHttp? _transport;
  CampusEducationApi? _education;
  CampusPhysicsApi? _physics;
  CampusMoocApi? _mooc;
  CampusCardApi? _card;
  CampusHttp get _http => _transport ??= _createHttp();
  CampusEducationApi get _edu => _education ??= CampusEducationApi(_http);
  CampusPhysicsApi get _lab => _physics ??= CampusPhysicsApi(_http);
  CampusMoocApi get _courses => _mooc ??= CampusMoocApi(_http);
  CampusCardApi get _electricity => _card ??= CampusCardApi(_http);

  late final ValueNotifier<CampusViewSnapshot> _stateNotifier =
      ValueNotifier<CampusViewSnapshot>(_buildSnapshot());

  ValueListenable<CampusViewSnapshot> get stateListenable => _stateNotifier;
  CampusViewSnapshot get state => _stateNotifier.value;

  CampusCredentials? _binding;
  CampusCredentials? _draft;
  CampusLoginChallenge? _challenge;
  bool _pendingUnbind = false;
  bool _showSchedule = true;
  bool _closed = false;
  int _epoch = 0;
  int _revision = 0;
  int _gradesGeneration = 0;
  String? _owner;
  CampusError? _loginError;
  CampusError? _storageError;
  Future<void>? _restore;
  Future<void>? _gatewayFlight;
  Future<void> _mutations = Future<void>.value();
  final Map<CampusSource, CampusDataset> _data =
      <CampusSource, CampusDataset>{};
  final Map<CampusSource, DateTime> _updatedAt = <CampusSource, DateTime>{};
  final Map<CampusSource, CampusError> _errors = <CampusSource, CampusError>{};
  final Map<CampusSource, Future<bool>> _refreshes =
      <CampusSource, Future<bool>>{};
  final Map<String, Map<String, String>> _gradeDetails =
      <String, Map<String, String>>{};
  CampusDorm? _dorm;

  int get campusBindingEpoch => _epoch;
  int get campusRevision => _revision;
  bool get isBound => _binding != null && !_pendingUnbind;
  bool get unbindingPending => _pendingUnbind;
  bool get showScheduleOnHome => _showSchedule;
  Uint8List? get captcha {
    final raw = _challenge?.captcha;
    return raw == null ? null : Uint8List.fromList(raw).asUnmodifiableView();
  }

  CampusError? get loginError => _loginError;
  CampusError? get storageError => _storageError;
  String? get loginIssue =>
      _loginError == null ? null : DomainErrorMessages.describe(_loginError!);
  String? get storageIssue => _storageError == null
      ? null
      : DomainErrorMessages.describe(_storageError!);
  CampusDorm? get dorm => _dorm;
  CampusDataset? data(CampusSource source) => _data[source];
  DateTime? updatedAt(CampusSource source) => _updatedAt[source];
  bool isRefreshing(CampusSource source) => _refreshes.containsKey(source);
  CampusError? sourceError(CampusSource source) => _errors[source];
  String? error(CampusSource source) {
    final typed = _errors[source];
    return typed == null ? null : DomainErrorMessages.describe(typed);
  }

  List<CampusEntry> get events => isBound
      ? List<CampusEntry>.unmodifiable(<CampusEntry>[
          for (final source in _timely)
            ...?_data[source]?.entries.where((row) => row.eventKind != null),
        ])
      : const <CampusEntry>[];

  Future<void> restore() => _restore ??= _load();

  Future<void> _load() async {
    try {
      final (:header, :payload) = await _cacheRepository.captureCampusHeader();
      if (_closed) return;
      _epoch = header.epoch;
      _pendingUnbind = header.unbindingPending;
      if (_pendingUnbind) {
        await _serialize(_finishUnbind);
        return;
      }
      final credentials = await _credentialStore.read();
      if (_closed) return;
      final owner = credentials == null
          ? null
          : AccountIdentity.hash(credentials.studentId);
      if (owner == null || owner != header.owner) return;
      _owner = owner;
      _binding = credentials;
      _showSchedule = header.showSchedule;
      final snapshot = _cacheRepository.decodeCapturedSnapshot(payload);
      if (_closed || snapshot == null) return;
      for (final source in CampusSource.values) {
        if (snapshot.corruptedSources.contains(source)) {
          _data.remove(source);
          _errors[source] = const CampusCorruptedSourceCacheError();
        } else if (snapshot.datasets[source] case final entry?) {
          _data[source] = CampusViewSnapshot.freezeDataset(entry.data);
          _updatedAt[source] = entry.at;
        }
      }
      for (final entry in snapshot.gradeDetails.entries) {
        _gradeDetails[entry.key] = Map<String, String>.unmodifiable(
          entry.value,
        );
      }
      if (snapshot.dorm != null) {
        _dorm = snapshot.dorm;
      }
    } on Object {
      if (!_closed) _storageError = const CampusRestoreFailedError();
    } finally {
      _changed();
    }
  }

  Future<void> _writeState({
    ({CampusSource source, CampusDataset data, DateTime at})? update,
    CampusDorm? updateDorm,
    Map<String, Map<String, String>>? gradeDetails,
  }) async {
    final dorm = updateDorm ?? _dorm;
    final saved = await _cacheRepository.saveCampusLocalSnapshot(
      CampusLocalSnapshot(
        epoch: _epoch,
        owner: _owner,
        unbindingPending: _pendingUnbind,
        showSchedule: _showSchedule,
        gradeDetails: gradeDetails ?? _gradeDetails,
        dorm: dorm,
        datasets: <CampusSource, ({DateTime at, CampusDataset data})>{
          for (final item in _data.entries)
            if (item.key != update?.source)
              item.key: (at: _updatedAt[item.key]!, data: item.value),
          if (update != null) update.source: (at: update.at, data: update.data),
        },
      ),
    );
    if (!saved) {
      throw StateError(
        DomainErrorMessages.describe(const CampusSaveFailedError()),
      );
    }
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _mutations.then((_) => action());
    _mutations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  bool _owns(int epoch) => !_closed && epoch == _epoch;

  CampusViewSnapshot _buildSnapshot() => CampusViewSnapshot(
    bindingEpoch: _epoch,
    revision: _revision,
    isBound: isBound,
    unbindingPending: _pendingUnbind,
    showScheduleOnHome: _showSchedule,
    captcha: _challenge?.captcha,
    loginError: _loginError,
    storageError: _storageError,
    dorm: _dorm,
    datasets: _data,
    updatedAt: _updatedAt,
    refreshingSources: _refreshes.keys.toSet(),
    sourceErrors: _errors,
    gradeDetails: _gradeDetails,
    events: events,
  );

  void syncNotifierOnly() {
    if (_closed) return;
    _stateNotifier.value = _buildSnapshot();
  }

  void _changed() {
    if (_closed) return;
    _revision++;
    syncNotifierOnly();
    notifyListeners();
  }

  Future<bool> signIn(
    String studentId,
    String password, {
    String captchaText = '',
  }) async {
    if (_closed || _pendingUnbind) return false;
    final binding = _binding;
    if (binding != null && binding.studentId != studentId) {
      _loginError = const CampusBoundStudentIdMismatchError();
      _changed();
      return false;
    }
    final epoch = _epoch;
    final current = _draft;
    final fresh =
        current == null ||
        current.studentId != studentId ||
        current.password != password;
    if (fresh) {
      _resetClients();
      _challenge = null;
      _draft = CampusCredentials(
        studentId: studentId,
        password: password,
        physicsPassword: binding?.physicsPassword,
      );
    }
    final draft = _draft!;
    final auth = CampusAuth(_http);
    try {
      final challenge = _challenge ?? await auth.begin(studentId);
      if (!_owns(epoch) || !identical(_draft, draft)) return false;
      _challenge = challenge;
      if (challenge?.captcha != null && (fresh || captchaText.trim().isEmpty)) {
        _loginError = const CampusCaptchaInputRequiredError();
        _changed();
        return false;
      }
      if (challenge != null) {
        await auth.signIn(challenge, password, captchaText);
      }
      return _serialize(() async {
        if (!_owns(epoch) || !identical(_draft, draft) || _pendingUnbind) {
          return false;
        }
        final confirmed = CampusCredentials(
          studentId: draft.studentId,
          password: draft.password,
          physicsPassword: _binding?.physicsPassword,
        );
        await _credentialStore.save(confirmed);
        if (binding == null) {
          _owner = AccountIdentity.hash(draft.studentId);
          ++_epoch;
          try {
            await _writeState();
          } on Object {
            _owner = null;
            await _credentialStore.clear();
            rethrow;
          }
        }
        _binding = confirmed;
        _draft = null;
        _challenge = null;
        _loginError = null;
        _storageError = null;
        _changed();
        return true;
      });
    } on Object catch (error) {
      if (_owns(epoch) && identical(_draft, draft)) {
        _challenge = null;
        _loginError = CampusError.fromException(error);
        _changed();
      }
      return false;
    }
  }

  void cancelSignIn() {
    if (_draft == null) return;
    _draft = null;
    _challenge = null;
    _loginError = null;
    _resetClients();
    _changed();
  }

  Future<void> _renewGateway() {
    final current = _gatewayFlight;
    if (current != null) return current;
    final credentials = _binding;
    if (credentials == null) {
      return Future<void>.error(
        const CampusAuthException(CampusAuthIssue.expired),
      );
    }
    final auth = CampusAuth(_http);
    final future = () async {
      final challenge = await auth.begin(credentials.studentId);
      if (challenge == null) return;
      if (challenge.captcha != null) {
        throw const CampusAuthException(CampusAuthIssue.captcha);
      }
      await auth.signIn(challenge, credentials.password, '');
    }();
    _gatewayFlight = future;
    return future.whenComplete(() {
      if (identical(_gatewayFlight, future)) _gatewayFlight = null;
    });
  }

  Future<bool> refresh(
    CampusSource source, {
    CampusClassroomQuery? classroom,
    CampusDorm? dorm,
    String? physicsPassword,
  }) {
    final credentials = _binding;
    if (!isBound || credentials == null) return Future<bool>.value(false);
    final existing = _refreshes[source];
    if (existing != null) return existing;
    final epoch = _epoch;
    final selectedDorm = dorm ?? _dorm;
    final candidate = physicsPassword == null
        ? credentials
        : CampusCredentials(
            studentId: credentials.studentId,
            password: credentials.password,
            physicsPassword: physicsPassword,
          );
    Future<CampusDataset> fetch() => switch (source) {
      CampusSource.schedule => _edu.schedule(),
      CampusSource.exams => _edu.exams(),
      CampusSource.grades => _edu.grades(),
      CampusSource.physics => _lab.read(
        candidate,
        reconnectGateway: _renewGateway,
        previous: _data[CampusSource.physics],
      ),
      CampusSource.mooc => _courses.read(),
      CampusSource.classrooms when classroom != null => _edu.classrooms(
        week: classroom.week,
        weekday: classroom.weekday,
        firstPeriod: classroom.firstPeriod,
        lastPeriod: classroom.lastPeriod,
        campus: classroom.campus,
      ),
      CampusSource.electricity when selectedDorm != null =>
        _electricity.electricity(selectedDorm),
      _ => Future<CampusDataset>.error(
        const CampusRequestException(CampusRequestFailure.configuration),
      ),
    };
    final task = () async {
      try {
        late CampusDataset next;
        try {
          next = await fetch();
        } on CampusAuthException catch (error) {
          if (error.issue != CampusAuthIssue.expired || !_owns(epoch)) rethrow;
          await _renewGateway();
          if (!_owns(epoch)) return false;
          next = await fetch();
        }
        return await _serialize(() async {
          if (!_owns(epoch) || !isBound) return false;
          if (source == CampusSource.physics && physicsPassword != null) {
            await _credentialStore.save(candidate);
            _binding = candidate;
          }
          final frozenNext = CampusViewSnapshot.freezeDataset(next);
          final at = _clock();
          Map<String, Map<String, String>>? nextGradeDetails;
          if (source == CampusSource.grades && _gradeDetails.isNotEmpty) {
            final previousScores = <String, String>{
              for (final entry
                  in _data[CampusSource.grades]?.entries ??
                      const <CampusEntry>[])
                entry.id: entry.subtitle,
            };
            final retained = <String, Map<String, String>>{};
            for (final entry in frozenNext.entries) {
              final cached = _gradeDetails[entry.id];
              if (cached != null &&
                  previousScores[entry.id] == entry.subtitle) {
                retained[entry.id] = cached;
              }
            }
            if (retained.length != _gradeDetails.length) {
              nextGradeDetails = retained;
            }
          }
          await _writeState(
            update: (source: source, data: frozenNext, at: at),
            updateDorm: source == CampusSource.electricity
                ? selectedDorm
                : null,
            gradeDetails: nextGradeDetails,
          );
          _data[source] = frozenNext;
          _updatedAt[source] = at;
          if (source == CampusSource.grades) _gradesGeneration++;
          if (nextGradeDetails != null) {
            _gradeDetails
              ..clear()
              ..addAll(nextGradeDetails);
          }
          if (source == CampusSource.electricity) _dorm = selectedDorm;
          if (_timely.contains(source)) await _refreshNotifications();
          _errors.remove(source);
          return true;
        });
      } on Object catch (error) {
        if (_owns(epoch)) _errors[source] = CampusError.fromException(error);
        return false;
      }
    }();
    _refreshes[source] = task;
    _changed();
    unawaited(
      task.whenComplete(() {
        if (identical(_refreshes[source], task)) _refreshes.remove(source);
        _changed();
      }),
    );
    return task;
  }

  Future<void> refreshTimely() async {
    await Future.wait<bool>(<Future<bool>>[
      for (final source in _timely) refresh(source),
      if (_showSchedule && !_data.containsKey(CampusSource.schedule))
        refresh(CampusSource.schedule),
    ]);
  }

  Future<CampusDataset?> scheduleForSemester(String semester) async {
    final current = _data[CampusSource.schedule];
    if (!isBound || current == null || !current.semesters.contains(semester)) {
      return null;
    }
    if (semester == current.semester) return current;
    final epoch = _epoch;
    CampusDataset result;
    try {
      result = await _edu.schedule(semester: semester);
    } on CampusAuthException catch (error) {
      if (error.issue != CampusAuthIssue.expired || !_owns(epoch)) rethrow;
      await _renewGateway();
      if (!_owns(epoch)) return null;
      result = await _edu.schedule(semester: semester);
    }
    return _owns(epoch) ? CampusViewSnapshot.freezeDataset(result) : null;
  }

  Future<Map<String, String>> gradeDetail(String id) async {
    if (!isBound ||
        !(_data[CampusSource.grades]?.entries.any((entry) => entry.id == id) ??
            false)) {
      return const <String, String>{};
    }
    final epoch = _epoch;
    final gradesGeneration = _gradesGeneration;
    if (_gradeDetails[id] case final saved?) return saved;
    Future<Map<String, String>> fetch() async {
      final edu = _edu;
      if (!edu.hasGradeDetailLink(id)) await edu.grades();
      return edu.gradeDetail(id);
    }

    Map<String, String> detail;
    try {
      detail = await fetch();
    } on CampusAuthException catch (error) {
      if (error.issue != CampusAuthIssue.expired || !_owns(epoch)) rethrow;
      await _renewGateway();
      if (!_owns(epoch)) return const <String, String>{};
      detail = await fetch();
    }
    return _serialize(() async {
      if (!_owns(epoch) ||
          !isBound ||
          detail.isEmpty ||
          gradesGeneration != _gradesGeneration) {
        return const <String, String>{};
      }
      final frozenDetail = Map<String, String>.unmodifiable(detail);
      final next = <String, Map<String, String>>{
        ..._gradeDetails,
        id: frozenDetail,
      };
      await _writeState(gradeDetails: next);
      _gradeDetails[id] = frozenDetail;
      syncNotifierOnly();
      return frozenDetail;
    });
  }

  Future<List<CampusCardOption>> buildings(CampusCardSite site) =>
      _withGatewayRetry(() => _electricity.buildings(site));

  Future<List<CampusCardOption>> rooms(CampusCardSite site, String building) =>
      _withGatewayRetry(() => _electricity.rooms(site, building));

  Future<T> _withGatewayRetry<T>(Future<T> Function() action) async {
    if (!isBound) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    final epoch = _epoch;
    try {
      return await action();
    } on CampusAuthException catch (error) {
      if (error.issue != CampusAuthIssue.expired || !_owns(epoch)) rethrow;
      await _renewGateway();
      if (!_owns(epoch)) {
        throw const CampusAuthException(CampusAuthIssue.expired);
      }
      return await action();
    }
  }

  Future<void> setShowSchedule(bool value) => _serialize(() async {
    if (!isBound || value == _showSchedule) return;
    final previous = _showSchedule;
    _showSchedule = value;
    try {
      await _writeState();
    } on Object {
      _showSchedule = previous;
      rethrow;
    }
    _changed();
  });

  Future<void> replan({bool clearVisible = false}) =>
      _serialize(() => _refreshNotifications(clearVisible: clearVisible));

  Future<void> _refreshNotifications({bool clearVisible = false}) async {
    if (!isBound) return;
    try {
      await _writeNotifications?.call(events, clearVisible: clearVisible);
      _storageError = null;
    } on Object {
      _storageError = const CampusNotificationScheduleError();
    }
    _changed();
  }

  Future<void> unbind() => _serialize(() async {
    if (!isBound && !_pendingUnbind) return;
    if (!_pendingUnbind) {
      ++_epoch;
      _pendingUnbind = true;
      _refreshes.clear();
      _challenge = null;
      _draft = null;
      _resetClients();
      _changed();
    }
    // Persist the fence before touching credentials, caches or Android alarms.
    await _writeState();
    await _finishUnbind();
  });

  Future<void> _finishUnbind() async {
    await _credentialStore.clear();
    await _writeNotifications?.call(const <CampusEntry>[], clearVisible: true);
    _data.clear();
    _gradeDetails.clear();
    _updatedAt.clear();
    _errors.clear();
    _binding = null;
    _owner = null;
    _dorm = null;
    _showSchedule = true;
    _pendingUnbind = false;
    try {
      await _writeState();
    } on Object {
      _pendingUnbind = true;
      rethrow;
    }
    _storageError = null;
    _changed();
  }

  (CampusMeeting, DateTime, int)? nextClass(DateTime now) {
    final schedule = _data[CampusSource.schedule];
    final start = schedule?.firstDay;
    if (!isBound || !_showSchedule || start == null) return null;
    final days = BeijingTime.dayDiff(now, start);
    if (days < 0) return null;
    final week = days ~/ 7 + 1;
    final weekday = BeijingTime.wallClock(now).weekday;
    const starts = <int>[480, 535, 610, 665, 840, 895, 970, 1025, 1170, 1225];
    (CampusMeeting, DateTime)? next;
    var remaining = 0;
    for (final meeting in schedule!.meetings) {
      if (meeting.weekday != weekday ||
          !meeting.weeks.contains(week) ||
          meeting.firstPeriod < 1 ||
          meeting.firstPeriod > starts.length) {
        continue;
      }
      final at = start.add(
        Duration(days: days, minutes: starts[meeting.firstPeriod - 1]),
      );
      if (at.isAfter(now)) {
        remaining++;
        if (next == null || at.isBefore(next.$2)) next = (meeting, at);
      }
    }
    return next == null ? null : (next.$1, next.$2, remaining);
  }

  void _resetClients() {
    _transport?.close();
    _transport = null;
    _education = null;
    _physics = null;
    _mooc = null;
    _card = null;
    _gatewayFlight = null;
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    _resetClients();
    _stateNotifier.dispose();
    super.dispose();
  }
}
