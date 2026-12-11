import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

enum CampusRequestFailure {
  unsafeAddress,
  redirect,
  network,
  response,
  malformed,
  configuration,
}

class CampusRequestException implements Exception {
  const CampusRequestException(this.code, [this.status]);
  final CampusRequestFailure code;
  final int? status;

  @override
  String toString() => 'CampusRequestException(${code.name}, $status)';
}

enum CampusVpnSite {
  education('http', '505c0e70383db2ebb7035169513d1ffa'),
  physics('http', 'ee536efb7808aac9b0bc36403333c380'),
  mooc('http', 'ca1e69080fcc45ac45bed760950fd677'),
  auth(
    'https',
    'b9fbab94ec37584ef499d74673ec2c940949105c7b30eca147702d9482299f99',
  ),
  hall(
    'https',
    '1e2b5c384f0dc42e4d0db781d590f8e2f8f129ae812718586ddba3948db7b103',
  ),
  card(
    'https',
    '6a312b2d860191c92db8c011e7e418eac2691c647e6e2b00de67552d70884967',
  );

  const CampusVpnSite(this.innerScheme, this.routeId);
  final String innerScheme;
  final String routeId;

  // The stable gateway route IDs identify the school's published proxy paths.
  // Requests always use TLS to the gateway, including routes named /http/.
  String get root => '/$innerScheme/webvpn$routeId';

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.https(CampusHttp.vpnHost, '$root$path', query);
}

class CampusHttpPage {
  const CampusHttpPage(
    this.uri,
    this.status,
    this.bytes, {
    this.gatewayAccessToken,
  });

  final Uri uri;
  final int status;
  final Uint8List bytes;
  final String? gatewayAccessToken;
}

typedef _StoredCookie = ({Cookie cookie, DateTime? expires, String path});

class CampusHttp {
  CampusHttp({Dio? dio, DateTime Function()? clock})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 14),
              sendTimeout: const Duration(seconds: 12),
            ),
          ),
      _clock = clock ?? DateTime.now;

  static const authHost = 'authserver.csust.edu.cn';
  static const vpnHost = 'vpn.csust.edu.cn';
  static const hallHost = 'ehall.csust.edu.cn';
  static const cardHost = 'hxyxh5.csust.edu.cn';
  static const cardSsoPath = '/berserker-auth/cas/login/wisedu';
  static const _hosts = {authHost, vpnHost, hallHost, cardHost};
  static const _redirects = {301, 302, 303, 307, 308};
  static const _maxRedirectHops = 15;
  // The card WebVPN GET was observed with a ticket redirect at hop index 15.
  static const _cardSsoRedirectHops = 16;
  static const _vpnSessionCookies = {
    'access_token',
    'GUESTSESSIONID',
    'rurl',
    'gate',
  };
  static const _maxResponseBytes = 4 * 1024 * 1024;
  final Dio _dio;
  final DateTime Function() _clock;
  final _cancel = CancelToken();
  final _cookies = <String, Map<(String, String), _StoredCookie>>{};
  int _vpnCookieEpoch = 0;
  bool _renewingVpn = false;

  void close() {
    _cookies.clear();
    _cancel.cancel();
    _dio.close(force: true);
  }

  bool get hasVpnAccessToken =>
      _cookies[vpnHost]?.keys.any((key) => key.$1 == 'access_token') ?? false;

  Future<void> duringVpnRenewal(Future<void> Function() renew) async {
    _vpnCookieEpoch++;
    _renewingVpn = true;
    try {
      await renew();
    } finally {
      _renewingVpn = false;
      _vpnCookieEpoch++;
    }
  }

  void forgetVpnSession() => _cookies[vpnHost]?.removeWhere(
    (key, _) => _vpnSessionCookies.contains(key.$1),
  );

  void forgetVpnRedirect() => _cookies[vpnHost]?.removeWhere(
    (key, _) => key.$1 == 'rurl' || key.$1 == 'gate',
  );

  void acceptGatewaySession(CampusHttpPage callback) {
    final token = callback.gatewayAccessToken;
    if (token == null || callback.uri.host != vpnHost) return;
    final jar = _cookies.putIfAbsent(vpnHost, () => {});
    jar.removeWhere((key, _) => key.$1 == 'access_token');
    jar[('access_token', '/')] = (
      cookie: Cookie('access_token', token),
      path: '/',
      expires: null,
    );
  }

  static bool isAllowed(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        !_hosts.contains(uri.host)) {
      return false;
    }
    if (uri.host != vpnHost) return true;
    final path = uri.path;
    return path == '/' ||
        path == '/enclient' ||
        path.startsWith('/enclient/') ||
        path == '/engateway' ||
        path.startsWith('/engateway/') ||
        CampusVpnSite.values.any(
          (site) => path == site.root || path.startsWith('${site.root}/'),
        );
  }

  Future<CampusHttpPage> request(
    Uri uri, {
    Map<String, String>? form,
    String? campusCardAuthorization,
    String? campusCardToken,
    bool vpnHandshake = false,
  }) async {
    var next = uri;
    var payload = form;
    final originalHost = uri.host;
    final maxHops =
        form == null &&
            originalHost == vpnHost &&
            uri.path == '${CampusVpnSite.card.root}$cardSsoPath'
        ? _cardSsoRedirectHops
        : _maxRedirectHops;
    final cookieEpoch = _vpnCookieEpoch;
    final canUpdateVpnSession = vpnHandshake || !_renewingVpn;
    for (var hops = 0; hops <= maxHops; hops++) {
      if (!isAllowed(next)) {
        throw const CampusRequestException(CampusRequestFailure.unsafeAddress);
      }
      final clean = next.removeFragment();
      if (hops != 0 &&
          next.hasFragment &&
          next.host == vpnHost &&
          (next.path == '/enclient/' || next.path == '/enclient')) {
        final fragment = next.fragment;
        const callback = '/login/wxLoginLoading?';
        final query = fragment.startsWith(callback)
            ? fragment.substring(callback.length)
            : fragment;
        final values = Uri(query: query).queryParametersAll['accessToken'];
        if (values?.length == 1 &&
            values!.single.isNotEmpty &&
            values.single.length <= 8192 &&
            RegExp(r'^[A-Za-z0-9._~+/%=-]+$').hasMatch(values.single)) {
          return CampusHttpPage(
            clean,
            200,
            Uint8List(0),
            gatewayAccessToken: values.single,
          );
        }
      }
      final cookies = _cookieHeader(clean);
      final userCardHeaders =
          originalHost == cardHost && clean.host == cardHost;
      final Response<ResponseBody> response;
      try {
        response = await _dio.requestUri<ResponseBody>(
          clean,
          data: payload,
          cancelToken: _cancel,
          options: Options(
            method: payload == null ? 'GET' : 'POST',
            contentType: payload == null
                ? null
                : Headers.formUrlEncodedContentType,
            headers: {
              if (cookies.isNotEmpty) 'cookie': cookies,
              if (userCardHeaders && campusCardAuthorization != null)
                'authorization': campusCardAuthorization,
              if (userCardHeaders && campusCardToken != null)
                'synjones-auth': campusCardToken,
            },
            followRedirects: false,
            responseType: ResponseType.stream,
            validateStatus: (status) => status != null,
          ),
        );
      } on DioException {
        throw const CampusRequestException(CampusRequestFailure.network);
      }
      final status = response.statusCode!;
      _rememberCookies(
        clean,
        response.headers['set-cookie'] ?? const [],
        canUpdateVpnSession && cookieEpoch == _vpnCookieEpoch,
      );
      final bytes = BytesBuilder(copy: false);
      try {
        await for (final chunk in response.data!.stream) {
          if (_redirects.contains(status)) {
            // Read only the headers of redirects.
            break;
          }
          if (bytes.length + chunk.length > _maxResponseBytes) {
            throw CampusRequestException(CampusRequestFailure.response, status);
          }
          bytes.add(chunk);
        }
      } on IOException {
        throw CampusRequestException(CampusRequestFailure.network, status);
      } on DioException {
        throw CampusRequestException(CampusRequestFailure.network, status);
      }
      if (!_redirects.contains(status)) {
        return CampusHttpPage(clean, status, bytes.takeBytes());
      }
      final locations = response.headers['location'];
      if (hops == maxHops ||
          locations?.length != 1 ||
          locations!.single.trim().isEmpty) {
        throw CampusRequestException(CampusRequestFailure.redirect, status);
      }
      final redirect = Uri.tryParse(locations.single);
      if (redirect == null) {
        throw CampusRequestException(CampusRequestFailure.redirect, status);
      }
      next = clean.resolveUri(redirect);
      if (status == 301 || status == 302 || status == 303) payload = null;
      if (payload != null) {
        throw CampusRequestException(CampusRequestFailure.redirect, status);
      }
    }
    throw const CampusRequestException(CampusRequestFailure.redirect);
  }

  void _rememberCookies(
    Uri uri,
    List<String> headers,
    bool canUpdateVpnSession,
  ) {
    if (headers.isEmpty) return;
    final byHost = _cookies.putIfAbsent(uri.host, () => {});
    for (final header in headers) {
      if (header.length > 8192) continue;
      final Cookie cookie;
      try {
        cookie = Cookie.fromSetCookieValue(header);
      } on FormatException {
        continue;
      }
      // Late source replies may still update source cookies. Only the current
      // handshake may update gateway auth cookies during a renewal.
      if (!canUpdateVpnSession &&
          uri.host == vpnHost &&
          (_vpnSessionCookies.contains(cookie.name) ||
              cookie.name == 'CASTGC' ||
              cookie.name == 'vpn_timestamp')) {
        continue;
      }
      final domain = cookie.domain?.toLowerCase().replaceFirst(
        RegExp(r'^\.'),
        '',
      );
      if (domain != null && domain != uri.host) continue;
      final supplied = cookie.path;
      final path = supplied != null && supplied.startsWith('/')
          ? supplied
          : uri.path.substring(
              0,
              uri.path.lastIndexOf('/').clamp(0, uri.path.length),
            );
      final maxAge = cookie.maxAge;
      final expires = maxAge == null
          ? cookie.expires
          : _clock().add(Duration(seconds: maxAge));
      final key = (cookie.name, path);
      if (expires != null && !expires.isAfter(_clock())) {
        byHost.remove(key);
      } else if (byHost.length < 128 || byHost.containsKey(key)) {
        byHost[key] = (cookie: cookie, path: path, expires: expires);
      }
    }
  }

  String _cookieHeader(Uri uri) {
    final byHost = _cookies[uri.host];
    if (byHost == null) return '';
    byHost.removeWhere(
      (_, value) => value.expires != null && !value.expires!.isAfter(_clock()),
    );
    final path = uri.path;
    final matching = byHost.values.where((value) {
      final scope = value.path;
      return path == scope ||
          path.startsWith(scope.endsWith('/') ? scope : '$scope/');
    }).toList()..sort((a, b) => b.path.length.compareTo(a.path.length));
    return matching
        .map((value) => '${value.cookie.name}=${value.cookie.value}')
        .join('; ');
  }
}
