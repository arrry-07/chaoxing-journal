import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/feedback_report.dart';
import 'app_log_recorder.dart';

class FeedbackEndpointConfig {
  const FeedbackEndpointConfig({
    this.baseUrl = const String.fromEnvironment(
      'FEEDBACK_SUPABASE_BASE_URL',
      defaultValue: 'https://pooyjftjyjfjswyxfstz.supabase.co',
    ),
    this.publishableKey =
        const String.fromEnvironment('FEEDBACK_SUPABASE_PUBLISHABLE_KEY'),
  });

  final String baseUrl;
  final String publishableKey;

  static final _origin =
      RegExp(r'^https://[^\s/?#@\\]+/?$', caseSensitive: false);
  static final _publishable = RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$');

  bool get isConfigured => _endpoint != null;

  Uri? get _endpoint {
    if (!_origin.hasMatch(baseUrl) || !_publishable.hasMatch(publishableKey)) {
      return null;
    }
    final origin = Uri.tryParse(baseUrl);
    if (origin == null ||
        origin.host.isEmpty ||
        origin.authority.contains('@')) {
      return null;
    }
    return origin.replace(path: '/rest/v1/feedback_reports');
  }
}

enum FeedbackSubmissionResult {
  received,
  reportIdConflict,
  sensitiveContent,
  rateLimited,
  unavailable,
  maintenance,
  unconfirmed,
  rejected,
  cancelled,
  connectionFailed,
}

class FeedbackSubmissionService {
  FeedbackSubmissionService({
    FeedbackEndpointConfig config = const FeedbackEndpointConfig(),
    HttpClientAdapter? adapter,
  })  : _endpoint = config._endpoint,
        _publishableKey = config.publishableKey,
        _dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 12),
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        )) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final Uri? _endpoint;
  final String _publishableKey;
  final Dio _dio;
  final _downgradedSubmissions = <(String, String)>{};

  bool get isConfigured => _endpoint != null;

  Future<FeedbackSubmissionResult> submit(
    FeedbackDraft draft, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      return FeedbackSubmissionResult.cancelled;
    }
    final endpoint = _endpoint;
    if (endpoint == null) return FeedbackSubmissionResult.unavailable;

    Future<Response<String>> send(Map<String, Object> payload) =>
        _dio.postUri<String>(
          endpoint,
          data: payload,
          cancelToken: cancelToken,
          options: Options(
            contentType: Headers.jsonContentType,
            headers: {
              'apikey': _publishableKey,
              'x-feedback-submission-key': draft.submissionKey,
              'Prefer': 'return=minimal',
            },
          ),
        );

    try {
      final identity = (draft.submissionKey, draft.reportId);
      final payload = draft.toSupabaseJson();
      if (_downgradedSubmissions.contains(identity)) {
        payload.remove('diagnostics');
      }
      var response = await send(payload);
      if (payload.containsKey('diagnostics') &&
          _missingDiagnosticsColumn(response)) {
        unawaited(AppLogRecorder.foreground.recordWarning(
          tag: 'feedback',
          code: 'diagnostics_column_unavailable',
          message: 'Feedback retried against the previous schema',
        ));
        // The old schema may accept this insert even if its response is lost.
        // Keep the same payload on retries after the database is migrated.
        _downgradedSubmissions.add(identity);
        response = await send({...payload}..remove('diagnostics'));
      }
      return _classify(response.statusCode, response.data);
    } on DioException catch (error) {
      // Dio exceptions can contain the full request. Only classify the type.
      return switch (error.type) {
        DioExceptionType.cancel => FeedbackSubmissionResult.cancelled,
        DioExceptionType.connectionError ||
        DioExceptionType.badCertificate =>
          FeedbackSubmissionResult.connectionFailed,
        _ => FeedbackSubmissionResult.unconfirmed,
      };
    }
  }

  static final _diagnosticsColumn = RegExp(r'\bdiagnostics\b');

  static bool _missingDiagnosticsColumn(Response<String> response) {
    final body = response.data;
    if (response.statusCode != 400 || body == null) return false;
    try {
      final error = jsonDecode(body);
      return error is Map &&
          (error['code'] == 'PGRST204' || error['code'] == '42703') &&
          _diagnosticsColumn.hasMatch(body);
    } on FormatException {
      return false;
    }
  }

  static FeedbackSubmissionResult _classify(int? status, String? body) {
    switch (status) {
      case 201:
        if (body == null || body.isEmpty) {
          return FeedbackSubmissionResult.received;
        }
      case 409:
        if (_matches(body, 'PT409', 'feedback_already_received')) {
          return FeedbackSubmissionResult.received;
        }
        if (_matches(body, 'PT409', 'feedback_report_id_conflict')) {
          return FeedbackSubmissionResult.reportIdConflict;
        }
      case 422:
        if (_matches(body, 'PT422', 'feedback_sensitive_content')) {
          return FeedbackSubmissionResult.sensitiveContent;
        }
      case 429:
        return FeedbackSubmissionResult.rateLimited;
      case 401 || 403:
        return FeedbackSubmissionResult.unavailable;
      case 503:
        if (_matches(body, 'PT503', 'feedback_unavailable')) {
          return FeedbackSubmissionResult.maintenance;
        }
    }
    if (status == null || status >= 500 || (status >= 200 && status < 300)) {
      return FeedbackSubmissionResult.unconfirmed;
    }
    return FeedbackSubmissionResult.rejected;
  }

  static bool _matches(String? body, String code, String message) {
    if (body == null || body.isEmpty) return false;
    try {
      final json = jsonDecode(body);
      return json is Map && json['code'] == code && json['message'] == message;
    } on FormatException {
      return false;
    }
  }

  void dispose() => _dio.close(force: true);
}
