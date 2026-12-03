import 'package:dio/dio.dart';

class SupabaseEndpointConfig {
  const SupabaseEndpointConfig({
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

  bool get isConfigured => resolveEndpoint('/rest/v1/') != null;

  Uri? resolveEndpoint(String path) {
    if (!_origin.hasMatch(baseUrl) || !_publishable.hasMatch(publishableKey)) {
      return null;
    }
    final origin = Uri.tryParse(baseUrl);
    if (origin == null ||
        origin.host.isEmpty ||
        origin.authority.contains('@')) {
      return null;
    }
    return origin.replace(path: path);
  }

  static Dio createDioClient({HttpClientAdapter? adapter}) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        followRedirects: false,
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    if (adapter != null) dio.httpClientAdapter = adapter;
    return dio;
  }
}
