import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../local/campus/campus_auth.dart';
import '../local/campus/campus_card_api.dart';
import '../local/campus/campus_credential_store.dart';
import '../local/campus/campus_education_api.dart';
import '../local/campus/campus_http.dart';
import '../local/campus/campus_mooc_api.dart';
import '../local/campus/campus_physics_api.dart';
import '../models/account_identity.dart';
import '../models/beijing_time.dart';
import '../models/campus/campus_data.dart';

typedef CampusNotificationWriter = Future<void>
    Function(List<CampusEntry> events, {required bool clearVisible});

class CampusStore extends ChangeNotifier {
  CampusStore({
    CampusCredentialStore credentials = const CampusCredentialStore(),
    CampusHttp Function()? createHttp,
    CampusNotificationWriter? writeNotifications,
    DateTime Function()? clock,
  })  : _credentialStore = credentials,
        _createHttp = createHttp ?? CampusHttp.new,
        _writeNotifications = writeNotifications,
        _clock = clock ?? DateTime.now;

  static const _key = 'csust_campus_local_v1';
  static const _timely = [
    CampusSource.exams,
    CampusSource.physics,
    CampusSource.mooc
  ];
  final CampusCredentialStore _credentialStore;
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
  String? _loginIssue;
  String? _storageIssue;
  Future<void>? _restore;
  Future<void>? _gatewayFlight;
  Future<void> _mutations = Future.value();
  final _data = <CampusSource, CampusDataset>{};
  final _updatedAt = <CampusSource, DateTime>{};
  final _errors = <CampusSource, String>{};
  final _refreshes = <CampusSource, Future<bool>>{};
  final _gradeDetails = <String, Map<String, String>>{};
  CampusDorm? _dorm;

  int get campusBindingEpoch => _epoch;
  int get campusRevision => _revision;
  bool get isBound => _binding != null && !_pendingUnbind;
  bool get unbindingPending => _pendingUnbind;
  bool get showScheduleOnHome => _showSchedule;
  Uint8List? get captcha => _challenge?.captcha;
  String? get loginIssue => _loginIssue;
  String? get storageIssue => _storageIssue;
  CampusDorm? get dorm => _dorm;
  CampusDataset? data(CampusSource source) => _data[source];
  DateTime? updatedAt(CampusSource source) => _updatedAt[source];
  bool isRefreshing(CampusSource source) => _refreshes.containsKey(source);
  String? error(CampusSource source) => _errors[source];
  List<CampusEntry> get events => isBound
      ? [
          for (final source in _timely)
            ...?_data[source]?.entries.where((row) => row.eventKind != null)
        ]
      : const [];

  Future<void> restore() => _restore ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_closed) return;
      final raw = prefs.getString(_key);
      final config = raw == null
          ? <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>;
      _epoch = config['epoch'] as int? ?? 0;
      _pendingUnbind = config['campusUnbindingPending'] == true;
      if (_pendingUnbind) {
        await _serialize(_finishUnbind);
        return;
      }
      final credentials = await _credentialStore.read();
      if (_closed) return;
      final owner = credentials == null
          ? null
          : AccountIdentity.hash(credentials.studentId);
      if (owner == null || owner != config['owner']) return;
      _owner = owner;
      _binding = credentials;
      _showSchedule = config['showSchedule'] != false;
      final cached = config['data'] as Map<String, dynamic>? ?? const {};
      for (final source in CampusSource.values) {
        final row = cached[source.name];
        if (row is! Map<String, dynamic>) continue;
        try {
          _data[source] =
              CampusDataset.fromJson(row['payload'] as Map<String, dynamic>);
          _updatedAt[source] = DateTime.fromMillisecondsSinceEpoch(
              row['at'] as int,
              isUtc: true);
        } on Object {
          _data.remove(source);
          _errors[source] = '本机缓存无法读取，请刷新';
        }
      }
      if (config['gradeDetails'] case final Map<String, dynamic> snapshots) {
        for (final entry in snapshots.entries) {
          final fields = entry.value;
          if (fields is Map<String, dynamic> &&
              fields.values.every((value) => value is String)) {
            _gradeDetails[entry.key] =
                Map<String, String>.unmodifiable(fields.cast<String, String>());
          }
        }
      }
      if (config['dorm'] case final Map<String, dynamic> dorm) {
        final site = CampusCardSite.values
            .where((site) => site.name == dorm['site'])
            .firstOrNull;
        if (site != null &&
            dorm['building'] is String &&
            dorm['room'] is String &&
            dorm['buildingLabel'] is String &&
            dorm['roomLabel'] is String) {
          _dorm = (
            site: site,
            building: (
              id: dorm['building'] as String,
              label: dorm['buildingLabel'] as String
            ),
            room: (
              id: dorm['room'] as String,
              label: dorm['roomLabel'] as String
            )
          );
        }
      }
    } on Object {
      _storageIssue = '校园记录暂时无法恢复';
    } finally {
      _changed();
    }
  }

  Future<void> _writeState({
    ({CampusSource source, CampusDataset data, DateTime at})? update,
    CampusDorm? updateDorm,
    Map<String, Map<String, String>>? gradeDetails,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final dorm = updateDorm ?? _dorm;
    final saved = await prefs.setString(
        _key,
        jsonEncode({
          'epoch': _epoch,
          'owner': _owner,
          'campusUnbindingPending': _pendingUnbind,
          'showSchedule': _showSchedule,
          'gradeDetails': gradeDetails ?? _gradeDetails,
          if (dorm != null)
            'dorm': {
              'site': dorm.site.name,
              'building': dorm.building.id,
              'buildingLabel': dorm.building.label,
              'room': dorm.room.id,
              'roomLabel': dorm.room.label,
            },
          'data': {
            for (final item in _data.entries)
              if (item.key != update?.source)
                item.key.name: {
                  'at': _updatedAt[item.key]!.millisecondsSinceEpoch,
                  'payload': item.value.toJson(),
                },
            if (update != null)
              update.source.name: {
                'at': update.at.millisecondsSinceEpoch,
                'payload': update.data.toJson(),
              },
          },
        }));
    if (!saved) throw StateError('校园记录未能保存');
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _mutations.then((_) => action());
    _mutations =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  bool _owns(int epoch) => !_closed && epoch == _epoch;
  void _changed() {
    if (_closed) return;
    _revision++;
    notifyListeners();
  }

  Future<bool> signIn(String studentId, String password,
      {String captchaText = ''}) async {
    if (_closed || _pendingUnbind) return false;
    final binding = _binding;
    if (binding != null && binding.studentId != studentId) {
      _loginIssue = '请使用已经绑定的校园学号';
      _changed();
      return false;
    }
    final epoch = _epoch;
    final current = _draft;
    final fresh = current == null ||
        current.studentId != studentId ||
        current.password != password;
    if (fresh) {
      _resetClients();
      _challenge = null;
      _draft = CampusCredentials(
          studentId: studentId,
          password: password,
          physicsPassword: binding?.physicsPassword);
    }
    final draft = _draft!;
    final auth = CampusAuth(_http);
    try {
      final challenge = _challenge ?? await auth.begin(studentId);
      if (!_owns(epoch) || !identical(_draft, draft)) return false;
      _challenge = challenge;
      if (challenge?.captcha != null && (fresh || captchaText.trim().isEmpty)) {
        _loginIssue = '请输入图形验证码';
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
          } catch (_) {
            _owner = null;
            await _credentialStore.clear();
            rethrow;
          }
        }
        _binding = confirmed;
        _draft = null;
        _challenge = null;
        _loginIssue = null;
        _storageIssue = null;
        _changed();
        return true;
      });
    } on Object catch (error) {
      if (_owns(epoch) && identical(_draft, draft)) {
        _challenge = null;
        _loginIssue = _message(error);
        _changed();
      }
      return false;
    }
  }

  void cancelSignIn() {
    if (_draft == null) return;
    _draft = null;
    _challenge = null;
    _loginIssue = null;
    _resetClients();
    _changed();
  }

  Future<void> _renewGateway() {
    final current = _gatewayFlight;
    if (current != null) return current;
    final credentials = _binding;
    if (credentials == null) {
      return Future.error(const CampusAuthException(CampusAuthIssue.expired));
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
    if (!isBound || credentials == null) return Future.value(false);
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
          CampusSource.physics => _lab.read(candidate,
              reconnectGateway: _renewGateway,
              previous: _data[CampusSource.physics]),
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
          _ => Future.error(
              const CampusRequestException(CampusRequestFailure.configuration)),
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
          final at = _clock();
          Map<String, Map<String, String>>? nextGradeDetails;
          if (source == CampusSource.grades && _gradeDetails.isNotEmpty) {
            final previousScores = {
              for (final entry in _data[CampusSource.grades]?.entries ??
                  const <CampusEntry>[])
                entry.id: entry.subtitle,
            };
            final retained = <String, Map<String, String>>{};
            for (final entry in next.entries) {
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
              update: (source: source, data: next, at: at),
              updateDorm:
                  source == CampusSource.electricity ? selectedDorm : null,
              gradeDetails: nextGradeDetails);
          _data[source] = next;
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
        if (_owns(epoch)) _errors[source] = _message(error);
        return false;
      }
    }();
    _refreshes[source] = task;
    _changed();
    unawaited(task.whenComplete(() {
      if (identical(_refreshes[source], task)) _refreshes.remove(source);
      _changed();
    }));
    return task;
  }

  Future<void> refreshTimely() async {
    await Future.wait([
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
    return _owns(epoch) ? result : null;
  }

  Future<Map<String, String>> gradeDetail(String id) async {
    if (!isBound ||
        !(_data[CampusSource.grades]?.entries.any((entry) => entry.id == id) ??
            false)) {
      return const {};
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
      if (!_owns(epoch)) return const {};
      detail = await fetch();
    }
    return _serialize(() async {
      if (!_owns(epoch) ||
          !isBound ||
          detail.isEmpty ||
          gradesGeneration != _gradesGeneration) {
        return const {};
      }
      final next = {
        ..._gradeDetails,
        id: Map<String, String>.unmodifiable(detail)
      };
      await _writeState(gradeDetails: next);
      _gradeDetails[id] = next[id]!;
      return next[id]!;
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
        } catch (_) {
          _showSchedule = previous;
          rethrow;
        }
        _changed();
      });

  Future<void> replan({bool clearVisible = false}) => _serialize(
        () => _refreshNotifications(clearVisible: clearVisible),
      );

  Future<void> _refreshNotifications({bool clearVisible = false}) async {
    if (!isBound) return;
    try {
      await _writeNotifications?.call(events, clearVisible: clearVisible);
      _storageIssue = null;
    } on Object {
      _storageIssue = '校园提醒暂未排程，下次打开应用时重试';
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
    await _writeNotifications?.call(const [], clearVisible: true);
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
    } catch (_) {
      _pendingUnbind = true;
      rethrow;
    }
    _storageIssue = null;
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
    const starts = [480, 535, 610, 665, 840, 895, 970, 1025, 1170, 1225];
    (CampusMeeting, DateTime)? next;
    var remaining = 0;
    for (final meeting in schedule!.meetings) {
      if (meeting.weekday != weekday ||
          !meeting.weeks.contains(week) ||
          meeting.firstPeriod < 1 ||
          meeting.firstPeriod > starts.length) {
        continue;
      }
      final at = start
          .add(Duration(days: days, minutes: starts[meeting.firstPeriod - 1]));
      if (at.isAfter(now)) {
        remaining++;
        if (next == null || at.isBefore(next.$2)) next = (meeting, at);
      }
    }
    return next == null ? null : (next.$1, next.$2, remaining);
  }

  static String _message(Object error) => switch (error) {
        CampusAuthException(issue: CampusAuthIssue.credentials) =>
          '统一认证账号或密码有误',
        CampusAuthException(issue: CampusAuthIssue.captcha) =>
          '学校要求图形验证码，请重新验证校园账号',
        CampusAuthException(issue: CampusAuthIssue.profile) =>
          '请先去学校统一认证页面完善资料',
        CampusAuthException(issue: CampusAuthIssue.platformPassword) =>
          '大物实验平台拒绝了密码',
        CampusAuthException() => '校园登录状态已过期，请重新验证',
        CampusRequestException(code: CampusRequestFailure.configuration) =>
          '这项校园查询还缺少配置',
        CampusRequestException(code: CampusRequestFailure.malformed) =>
          '校园页面格式异常，已保留上次记录',
        _ => '校园服务暂不可用，已保留上次记录',
      };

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
    super.dispose();
  }
}
