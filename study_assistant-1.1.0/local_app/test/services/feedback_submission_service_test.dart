import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_version.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/feedback_submission_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;
  RequestOptions? request;
  List<int>? body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    body = await requestStream?.expand((part) => part).toList();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

final _draft = FeedbackDraft.create(
  FeedbackContent(
    category: FeedbackCategory.bug,
    problem: '合成问题🙂',
    platform: 'android',
    osVersion: 'Android 15',
  ),
  now: DateTime.utc(2026, 11, 28),
  random: Random(11),
);
const _config = FeedbackEndpointConfig(
  baseUrl: 'https://fixture.supabase.co/',
  publishableKey: 'sb_publishable_fixture',
);
const _confirmed = '{"code":"PT409","message":"feedback_already_received"}';
const _collision = '{"code":"PT409","message":"feedback_report_id_conflict"}';

FeedbackSubmissionService _service(
  _Adapter adapter, [
  FeedbackEndpointConfig config = _config,
]) {
  final service = FeedbackSubmissionService(config: config, adapter: adapter);
  addTearDown(service.dispose);
  return service;
}

void main() {
  test(
    'only a missing diagnostics column retries the same submission without it',
    () async {
      final draft = FeedbackDraft.create(
        FeedbackContent(
          category: FeedbackCategory.bug,
          problem: '合成问题',
          platform: 'android',
          osVersion: 'Android 15',
          diagnostics: '同步部分成功',
        ),
      );
      for (final (status, code, column, retry) in [
        (400, 'PGRST204', 'diagnostics', true),
        (400, '42703', 'diagnostics', true),
        (400, '42703', 'contact', false),
        (400, 'PGRST100', 'diagnostics', false),
        (409, 'PGRST204', 'diagnostics', false),
      ]) {
        final attempts = <Map<String, dynamic>>[];
        late final _Adapter adapter;
        adapter = _Adapter((options) async {
          attempts.add(
            jsonDecode(utf8.decode(adapter.body!)) as Map<String, dynamic>,
          );
          expect(
            options.headers['x-feedback-submission-key'],
            draft.submissionKey,
          );
          if (attempts.length == 2) return ResponseBody.fromString('', 201);
          return ResponseBody.fromString(
            jsonEncode({
              'code': code,
              'message': "Could not find the '$column' column",
            }),
            status,
          );
        });
        expect(
          await _service(adapter).submit(draft),
          retry
              ? FeedbackSubmissionResult.received
              : FeedbackSubmissionResult.rejected,
        );
        final expectedPayload = draft.toSupabaseJson(
          appVersion: AppVersion.name,
          buildCode: AppVersion.code,
        );
        expect(attempts.first, expectedPayload);
        expect(attempts, hasLength(retry ? 2 : 1));
        if (retry) {
          expect(attempts.last, {...expectedPayload}..remove('diagnostics'));
        }
      }
    },
  );

  test('a timed-out downgrade stays identical after the migration', () async {
    final content = FeedbackContent(
      category: FeedbackCategory.bug,
      problem: '合成问题',
      platform: 'android',
      osVersion: 'Android 15',
      diagnostics: '同步部分成功',
    );
    final draft = FeedbackDraft.create(content);
    final newDraft = FeedbackDraft.create(content);
    final attempts = <(String, Map<String, dynamic>)>[];
    late final _Adapter adapter;
    adapter = _Adapter((options) async {
      final key = options.headers['x-feedback-submission-key'] as String;
      final body =
          jsonDecode(utf8.decode(adapter.body!)) as Map<String, dynamic>;
      attempts.add((key, body));
      if (attempts.length == 1) {
        return ResponseBody.fromString(
          '{"code":"PGRST204","message":"Column diagnostics missing"}',
          400,
        );
      }
      if (attempts.length == 2) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      if (key == newDraft.submissionKey) {
        return ResponseBody.fromString('', 201);
      }
      return ResponseBody.fromString(
        body.containsKey('diagnostics')
            ? '{"code":"PT409","message":"feedback_submission_conflict"}'
            : _confirmed,
        409,
      );
    });
    final service = _service(adapter);

    expect(await service.submit(draft), FeedbackSubmissionResult.unconfirmed);
    expect(await service.submit(draft), FeedbackSubmissionResult.received);
    expect(await service.submit(newDraft), FeedbackSubmissionResult.received);
    expect(attempts.map((attempt) => attempt.$1), [
      draft.submissionKey,
      draft.submissionKey,
      draft.submissionKey,
      newDraft.submissionKey,
    ]);
    Map<String, Object> jsonOf(FeedbackDraft item) => item.toSupabaseJson(
      appVersion: AppVersion.name,
      buildCode: AppVersion.code,
    );
    expect(attempts.map((attempt) => attempt.$2), [
      jsonOf(draft),
      jsonOf(draft)..remove('diagnostics'),
      jsonOf(draft)..remove('diagnostics'),
      jsonOf(newDraft),
    ]);
  });

  test(
    'posts exactly the safe JSON and only feedback-specific headers',
    () async {
      final adapter = _Adapter((_) async => ResponseBody.fromString('', 201));
      expect(
        await _service(adapter).submit(_draft),
        FeedbackSubmissionResult.received,
      );
      final request = adapter.request!;
      expect(request.method, 'POST');
      expect(
        request.uri,
        Uri.parse('https://fixture.supabase.co/rest/v1/feedback_reports'),
      );
      expect(request.followRedirects, isFalse);
      expect(request.connectTimeout, const Duration(seconds: 8));
      expect(request.sendTimeout, const Duration(seconds: 10));
      expect(request.receiveTimeout, const Duration(seconds: 12));
      final headers = request.headers.map(
        (key, value) => MapEntry(key.toLowerCase(), value),
      );
      expect(headers, {
        'apikey': 'sb_publishable_fixture',
        'x-feedback-submission-key': _draft.submissionKey,
        'content-type': 'application/json',
        'prefer': 'return=minimal',
        'content-length': adapter.body!.length.toString(),
      });
      expect(
        jsonDecode(utf8.decode(adapter.body!)),
        _draft.toSupabaseJson(
          appVersion: AppVersion.name,
          buildCode: AppVersion.code,
        ),
      );
    },
  );

  test(
    'only 201 or the exact database acknowledgement confirms delivery',
    () async {
      for (final (status, body, expected) in [
        (201, '', FeedbackSubmissionResult.received),
        (
          201,
          'not the expected empty response',
          FeedbackSubmissionResult.unconfirmed,
        ),
        (200, '', FeedbackSubmissionResult.unconfirmed),
        (204, '', FeedbackSubmissionResult.unconfirmed),
        (409, _confirmed, FeedbackSubmissionResult.received),
        (409, _collision, FeedbackSubmissionResult.reportIdConflict),
        (
          409,
          '{"code":"23505","message":"feedback_already_received"}',
          FeedbackSubmissionResult.rejected,
        ),
        (
          409,
          '{"code":"PT409","message":"feedback_submission_conflict"}',
          FeedbackSubmissionResult.rejected,
        ),
        (409, 'invalid json', FeedbackSubmissionResult.rejected),
        (409, '[]', FeedbackSubmissionResult.rejected),
        (302, '', FeedbackSubmissionResult.rejected),
        (401, '', FeedbackSubmissionResult.unavailable),
        (403, '', FeedbackSubmissionResult.unavailable),
        (
          422,
          '{"code":"PT422","message":"feedback_sensitive_content"}',
          FeedbackSubmissionResult.sensitiveContent,
        ),
        (422, '', FeedbackSubmissionResult.rejected),
        (429, '', FeedbackSubmissionResult.rateLimited),
        (
          503,
          '{"code":"PT503","message":"feedback_unavailable"}',
          FeedbackSubmissionResult.maintenance,
        ),
        (503, '', FeedbackSubmissionResult.unconfirmed),
      ]) {
        final adapter = _Adapter(
          (_) async => ResponseBody.fromString(body, status),
        );
        expect(
          await _service(adapter).submit(_draft),
          expected,
          reason: '$status $body',
        );
      }
    },
  );

  test(
    'unconfigured endpoints and non-public keys cannot reach the network',
    () async {
      expect(_config.isConfigured, isTrue);
      final adapter = _Adapter((_) async => ResponseBody.fromString('', 201));
      for (final url in [
        'http://fixture.supabase.co',
        'https://',
        'https://test@fixture.supabase.co',
        'https://@fixture.supabase.co',
        'https://fixture.supabase.co/rest',
        'https://fixture.supabase.co/a/..',
        'https://fixture.supabase.co/#',
        'https://fixture.supabase.co/?',
        'https://fixture.supabase.co?other=1',
      ]) {
        final service = _service(
          adapter,
          FeedbackEndpointConfig(
            baseUrl: url,
            publishableKey: 'sb_publishable_fixture',
          ),
        );
        expect(service.isConfigured, isFalse, reason: url);
        expect(
          await service.submit(_draft),
          FeedbackSubmissionResult.unavailable,
        );
      }
      final key = _service(
        adapter,
        const FeedbackEndpointConfig(
          baseUrl: 'https://fixture.supabase.co',
          publishableKey: 'sb_secret_fixture',
        ),
      );
      expect(await key.submit(_draft), FeedbackSubmissionResult.unavailable);
      expect(adapter.request, isNull);
    },
  );

  test(
    'timeouts, connection errors and cancellation are distinguishable',
    () async {
      for (final (type, result) in [
        (
          DioExceptionType.connectionTimeout,
          FeedbackSubmissionResult.unconfirmed,
        ),
        (DioExceptionType.receiveTimeout, FeedbackSubmissionResult.unconfirmed),
        (DioExceptionType.sendTimeout, FeedbackSubmissionResult.unconfirmed),
        (
          DioExceptionType.connectionError,
          FeedbackSubmissionResult.connectionFailed,
        ),
      ]) {
        final service = _service(
          _Adapter((options) async {
            throw DioException(
              requestOptions: options,
              type: type,
              error: 'opaque test detail',
            );
          }),
        );
        expect(await service.submit(_draft), result);
      }
      final adapter = _Adapter((_) async => ResponseBody.fromString('', 201));
      final token = CancelToken()..cancel();
      expect(
        await _service(adapter).submit(_draft, cancelToken: token),
        FeedbackSubmissionResult.cancelled,
      );
      expect(adapter.request, isNull);
    },
  );
}
