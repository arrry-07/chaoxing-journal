import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../local/chaoxing_request_policy.dart';
import '../models/sync_report.dart';
import 'privacy_redactor.dart';

class AppLogBundle {
  const AppLogBundle({
    this.text = '',
    this.logCount = 0,
    this.byteLength = 0,
    this.truncated = false,
  });

  final String text;
  final int logCount;
  final int byteLength;
  final bool truncated;
}

class AppLogRecorder {
  AppLogRecorder({
    Directory? directory,
    bool background = false,
    DateTime Function()? clock,
  })  : _directory = directory,
        _engine = background ? 'bg' : 'fg',
        _clock = clock ?? DateTime.now;

  static final foreground = AppLogRecorder();
  static const _maxFileBytes = 128 * 1024;
  static const maxBundleChars = 4000;
  static const _maxLogs = 40;
  static final _frameLocation = RegExp(
    r'(?:package:(?:study_assistant(?:_mobile)?|flutter)/[a-zA-Z0-9_./-]+\.dart|dart:[a-zA-Z0-9_./-]+):\d+(?::\d+)?',
  );
  static const _summaryFields = {
    'schemaVersion',
    'exportedAtUtc',
    'appVersion',
    'syncPhase',
    'verificationRequiredStage',
    'attemptedAtUtc',
    'lastDataSuccessAtUtc',
    'lastCurrentSuccessAtUtc',
    'lastFullSuccessAtUtc',
    'syncScope',
    'plannedCourses',
    'skippedCourses',
    'reusedWorkDetails',
    'reusedWorkLists',
    'succeededCourses',
    'failedCourses',
  };
  static const _sourceFields = {
    'source',
    'phase',
    'succeededCourses',
    'failedCourses',
    'recordCount',
    'unconfirmedCount',
    'reasonCodes',
  };
  static const _issueFields = {
    'stage',
    'kind',
    'count',
    'circuitOpen',
    'maxRetryAfterSeconds',
    'httpStatuses',
  };
  static const _phaseNames = {
    'courseList',
    'formalWork',
    'classroomTasks',
    'exams',
    'taskEnginePlan',
  };
  static const _timingFields = {'count', 'elapsedMs', 'httpFailures'};
  static final _structuralLabel = RegExp(r'^[a-zA-Z0-9_.:+-]{1,80}$');

  final Directory? _directory;
  final String _engine;
  final DateTime Function() _clock;
  Future<void>? _pending;

  Future<void> flush() async {
    await _pending;
  }

  Future<Directory> _resolveDirectory() async {
    final directory = _directory;
    if (directory != null) return directory;
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/app_logs');
  }

  /// Use fixed operation labels and message templates. Never pass business
  /// data, response bodies, or an exception's string representation.
  Future<void> recordWarning({
    required String tag,
    required String code,
    required String message,
    StackTrace? stackTrace,
  }) =>
      _record('warn', tag, code, message, stackTrace);

  Future<void> recordError({
    required String tag,
    required String code,
    required String message,
    StackTrace? stackTrace,
  }) =>
      _record('error', tag, code, message, stackTrace);

  Future<void> _record(
    String level,
    String tag,
    String code,
    String message,
    StackTrace? stackTrace,
  ) {
    final timestamp = _clock().toUtc();
    final previous = _pending ?? Future<void>.value();
    late final Future<void> write;
    write = previous.then((_) async {
      try {
        final line = jsonEncode({
          'tsUtc': timestamp.toIso8601String(),
          'level': level,
          'engine': _engine,
          'tag': _singleLine(tag, 48),
          'code': _singleLine(code, 48),
          'message': _singleLine(message, 240),
          'frames': [
            if (stackTrace != null)
              for (final frame
                  in _frameLocation.allMatches(stackTrace.toString()).take(6))
                _singleLine(frame[0]!, 160),
          ],
        });
        final bytes = utf8.encode('$line\n');
        final directory =
            await (await _resolveDirectory()).create(recursive: true);
        final active = File('${directory.path}/$_engine.jsonl');
        if (await active.exists() &&
            await active.length() + bytes.length > _maxFileBytes) {
          final previous = File('${directory.path}/$_engine.1.jsonl');
          if (await previous.exists()) await previous.delete();
          await active.rename(previous.path);
        }
        await active.writeAsBytes(bytes, mode: FileMode.append);
      } catch (_) {
        // Diagnostics must never interfere with the operation being recorded.
      } finally {
        if (identical(_pending, write)) _pending = null;
      }
    });
    return _pending = write;
  }

  static String _singleLine(String value, int maxChars) =>
      PrivacyRedactor.redactText(value, maxChars: maxChars)
          .replaceAll(RegExp(r'[ \t\n]+'), ' ');

  /// [syncDiagnosticsJson] comes from the structural sync diagnostics exporter.
  Future<AppLogBundle> exportRecentBundle({
    String? syncDiagnosticsJson,
    DateTime? now,
  }) async {
    final end = (now ?? _clock()).toUtc();
    final start = end.subtract(const Duration(hours: 24));
    final entries = <({DateTime timestamp, String text})>[];
    try {
      await flush();
      final directory = await _resolveDirectory();
      for (final engine in ['fg', 'bg']) {
        for (final suffix in ['', '.1']) {
          final file = File('${directory.path}/$engine$suffix.jsonl');
          await _readEntries(file, engine, start, end, entries);
        }
      }
    } catch (_) {
      // The sync summary is still usable if app log storage is unavailable.
    }
    entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    final sync = _compactSyncDiagnostics(syncDiagnosticsJson);
    const syncHeading = '同步结构摘要\n';
    const logHeading = '近 24 小时运行日志\n';
    const clipped = '\n…（已截断）';
    final syncBudget = entries.isEmpty
        ? maxBundleChars - syncHeading.length
        : maxBundleChars ~/ 2 - syncHeading.length;
    var truncated = sync.length > syncBudget || entries.length > _maxLogs;
    final sections = <String>[];
    if (sync.isNotEmpty) {
      final syncText = sync.length > syncBudget
          ? PrivacyRedactor.limitText(sync, syncBudget - clipped.length) +
              clipped
          : sync;
      sections.add(syncHeading + syncText);
    }

    var remaining = maxBundleChars - sections.join('\n\n').length;
    if (sections.isNotEmpty) remaining -= 2;
    remaining -= logHeading.length;
    final lines = <String>[];
    for (final entry in entries.take(_maxLogs)) {
      final needed = entry.text.length + (lines.isEmpty ? 0 : 1);
      if (needed > remaining) {
        truncated = true;
        break;
      }
      lines.add(entry.text);
      remaining -= needed;
    }
    if (lines.isNotEmpty) sections.add(logHeading + lines.join('\n'));

    final text = sections.join('\n\n');
    if (PrivacyRedactor.hasSensitiveText(text, forDiagnostics: true)) {
      return const AppLogBundle(truncated: true);
    }
    return AppLogBundle(
      text: text,
      logCount: lines.length,
      byteLength: utf8.encode(text).length,
      truncated: truncated,
    );
  }

  static String _compactSyncDiagnostics(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return '';
      // Project the export onto the structural fields before serialization.
      final summary = _projectFields(decoded, _summaryFields);
      if (decoded['courseListShape'] case final Map<Object?, Object?> shape) {
        summary['courseListShape'] = CourseListShape.fromJson(shape).toJson();
      }
      if (decoded['phaseElapsedMs'] case final Map<Object?, Object?> phases) {
        summary['phaseElapsedMs'] = _projectFields(phases, _phaseNames);
      }
      if (decoded['requestTimings'] case final Map<Object?, Object?> timings) {
        summary['requestTimings'] = {
          for (final entry in timings.entries)
            if (entry.key case final String kind
                when kind == '其他' ||
                    kind == '课程列表' ||
                    ChaoxingRequestPolicy.stageForKind(kind) != 'courses')
              if (entry.value case final Map<Object?, Object?> timing)
                kind: _projectFields(timing, _timingFields),
        };
      }
      for (final (key, fields) in [
        ('sources', _sourceFields),
        ('issueGroups', _issueFields),
      ]) {
        if (decoded[key] case final List<Object?> rows) {
          summary[key] = [
            for (final row in rows.whereType<Map<Object?, Object?>>())
              _projectFields(row, fields),
          ];
        }
      }
      return summary.isEmpty ? '' : jsonEncode(summary);
    } on FormatException {
      return '';
    }
  }

  static Map<String, Object> _projectFields(
          Map<Object?, Object?> raw, Set<String> fields) =>
      {
        for (final field in fields)
          if (raw[field] case final List<Object?> values
              when field == 'reasonCodes' || field == 'httpStatuses')
            field: values.map(_diagnosticScalar).whereType<Object>().toList()
          else if (_diagnosticScalar(raw[field]) case final Object value)
            field: value,
      };

  static Object? _diagnosticScalar(Object? value) => switch (value) {
        int() || bool() => value,
        String() when _structuralLabel.hasMatch(value) =>
          PrivacyRedactor.redactText(value),
        _ => null,
      };

  static Future<void> _readEntries(
    File file,
    String engine,
    DateTime start,
    DateTime end,
    List<({DateTime timestamp, String text})> entries,
  ) async {
    List<String> lines;
    try {
      // Sized files keep feedback loading bounded even after a failed write.
      if (await file.length() > _maxFileBytes) return;
      lines = const LineSplitter().convert(
        utf8.decode(await file.readAsBytes(), allowMalformed: true),
      );
    } on FileSystemException {
      return;
    }
    for (final line in lines.reversed) {
      Object? decoded;
      try {
        decoded = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (decoded
          case {
            'tsUtc': final String ts,
            'level': final String level,
            'engine': final String storedEngine,
            'tag': final String tag,
            'code': final String code,
            'message': final String message,
            'frames': final List<dynamic> frames,
          }
          when storedEngine == engine &&
              (level == 'warn' || level == 'error')) {
        final timestamp = DateTime.tryParse(ts)?.toUtc();
        if (timestamp == null ||
            timestamp.isBefore(start) ||
            timestamp.isAfter(end)) {
          continue;
        }
        final text = [
          '${timestamp.toIso8601String()} [$engine/$level]',
          _singleLine(tag, 48),
          _singleLine(code, 48),
          _singleLine(message, 240),
          for (final frame in frames.whereType<String>().take(6))
            if (_frameLocation.matchAsPrefix(frame)?[0] == frame)
              _singleLine(frame, 160),
        ].where((part) => part.isNotEmpty).join(' ');
        entries.add((timestamp: timestamp, text: text));
      }
    }
  }
}
