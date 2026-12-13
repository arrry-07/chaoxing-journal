import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'campus_http.dart';
import 'campus_markup.dart';

enum CampusAuthIssue {
  credentials,
  captcha,
  profile,
  expired,
  platformPassword,
}

class CampusAuthException implements Exception {
  const CampusAuthException(this.issue);
  final CampusAuthIssue issue;

  @override
  String toString() => 'CampusAuthException(${issue.name})';
}

/// Runs two campus requests concurrently and unwraps [ParallelWaitError] so
/// callers still observe [CampusAuthException] (preferred) or the first
/// underlying [CampusRequestException] instead of Dart's wrapper error.
Future<(A, B)> campusWaitBoth<A, B>(Future<A> first, Future<B> second) async {
  try {
    return await (first, second).wait;
  } on ParallelWaitError<(A?, B?), (AsyncError?, AsyncError?)> catch (error) {
    final firstError = error.errors.$1;
    final secondError = error.errors.$2;
    if (firstError?.error is CampusAuthException) {
      Error.throwWithStackTrace(firstError!.error, firstError.stackTrace);
    }
    if (secondError?.error is CampusAuthException) {
      Error.throwWithStackTrace(secondError!.error, secondError.stackTrace);
    }
    final chosen = firstError ?? secondError;
    if (chosen != null) {
      Error.throwWithStackTrace(chosen.error, chosen.stackTrace);
    }
    rethrow;
  }
}

class CampusLoginChallenge {
  const CampusLoginChallenge._(
    this.studentId,
    this.captcha,
    this._postUri,
    this._fields,
    this._salt,
  );
  final String studentId;
  final Uint8List? captcha;
  final Uri _postUri;
  final Map<String, String> _fields;
  final String _salt;
}

class CampusAuth {
  const CampusAuth(this.http, {Random? random}) : _random = random;

  final CampusHttp http;
  final Random? _random;
  static final _ssoEntry = Uri.https(
    CampusHttp.vpnHost,
    '/enclient/api/users/admin/custom/page/login/sso/cas',
  );
  static const _aesChars = 'ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678';

  static bool _isProxiedAuth(Uri uri) =>
      uri.host == CampusHttp.vpnHost &&
      uri.path.startsWith('${CampusVpnSite.auth.root}/');

  static bool isLoginEndpoint(Uri uri) =>
      (uri.host == CampusHttp.authHost && uri.path == '/authserver/login') ||
      (uri.host == CampusHttp.vpnHost &&
          uri.path == '${CampusVpnSite.auth.root}/authserver/login');

  static Uri _authEndpoint(
    Uri pageUri,
    String path, [
    Map<String, String>? query,
  ]) => _isProxiedAuth(pageUri)
      ? CampusVpnSite.auth.uri(path, query)
      : Uri.https(CampusHttp.authHost, path, query);

  Future<void> renew(String studentId, String password) =>
      http.duringVpnRenewal(() async {
        if (http.hasVpnAccessToken) {
          switch (await CampusGateway(http).probe(vpnHandshake: true)) {
            case CampusGatewayStatus.active:
              return;
            case CampusGatewayStatus.uncertain:
              throw const CampusRequestException(CampusRequestFailure.network);
            case CampusGatewayStatus.expired:
              break;
          }
        }
        http.forgetVpnSession();
        final challenge = await begin(studentId);
        if (challenge == null) return;
        if (challenge.captcha != null) {
          throw const CampusAuthException(CampusAuthIssue.captcha);
        }
        await signIn(challenge, password, '');
      });

  Future<CampusHttpPage> _request(Uri uri, {Map<String, String>? form}) =>
      http.request(uri, form: form, vpnHandshake: true);

  Future<CampusLoginChallenge?> begin(String studentId) async {
    final page = await _continue(await _request(_ssoEntry));
    if (await _acceptLogin(page)) return null;
    final onAuthHost =
        page.uri.host == CampusHttp.authHost || _isProxiedAuth(page.uri);
    if (!onAuthHost) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    final document = campusDocument(page);
    _checkProfile(page, document);
    if (!isLoginEndpoint(page.uri)) {
      throw const CampusRequestException(CampusRequestFailure.unsafeAddress);
    }
    final form =
        document.querySelector('form#pwdFromId') ??
        document
            .querySelectorAll('form')
            .where(
              (element) =>
                  element.querySelector('input[name="execution"]') != null,
            )
            .firstOrNull;
    final execution = form
        ?.querySelector('input[name="execution"]')
        ?.attributes['value'];
    final salt = document
        .querySelector('input#pwdEncryptSalt, input[name="pwdEncryptSalt"]')
        ?.attributes['value']
        ?.trim();
    if (execution == null ||
        execution.isEmpty ||
        salt == null ||
        utf8.encode(salt).length < 16) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    final captchaReply = await _request(
      _authEndpoint(page.uri, '/authserver/checkNeedCaptcha.htl', {
        'username': studentId,
        '_': DateTime.now().millisecondsSinceEpoch.toString(),
      }),
    );
    final check = campusJson(captchaReply)['isNeed'];
    if (check is! bool) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    final Uint8List? captcha;
    if (check) {
      final image = await _request(
        _authEndpoint(page.uri, '/authserver/getCaptcha.htl', {
          '_': DateTime.now().millisecondsSinceEpoch.toString(),
        }),
      );
      if (image.status != 200 ||
          image.bytes.isEmpty ||
          image.bytes.length > 512 * 1024) {
        throw const CampusAuthException(CampusAuthIssue.captcha);
      }
      captcha = image.bytes;
    } else {
      captcha = null;
    }
    return CampusLoginChallenge._(studentId, captcha, page.uri, {
      'execution': execution,
      '_eventId': 'submit',
      'cllt': 'userNameLogin',
      'dllt': 'generalLogin',
      'lt': form?.querySelector('input[name="lt"]')?.attributes['value'] ?? '',
    }, salt);
  }

  Future<void> signIn(
    CampusLoginChallenge challenge,
    String password,
    String captcha,
  ) async {
    if (challenge.captcha != null && captcha.trim().isEmpty) {
      throw const CampusAuthException(CampusAuthIssue.captcha);
    }
    final encrypted = await _encrypt(password, challenge._salt, _random);
    http.forgetVpnRedirect();
    final page = await _continue(
      await _request(
        challenge._postUri,
        form: {
          ...challenge._fields,
          'username': challenge.studentId,
          'password': encrypted,
          'captcha': captcha.trim(),
        },
      ),
    );
    if (await _acceptLogin(page)) return;
    final document = page.status == 200
        ? campusDocument(page)
        : html_parser.parse(utf8.decode(page.bytes, allowMalformed: true));
    _checkProfile(page, document);
    final failure =
        document.querySelector('#showErrorTip, #msg')?.text.trim() ?? '';
    if (failure.contains('验证码')) {
      throw const CampusAuthException(CampusAuthIssue.captcha);
    }
    if (failure.contains('密码') ||
        failure.contains('用户名') ||
        failure.contains('账号') ||
        (isLoginEndpoint(page.uri) && page.status == 401)) {
      throw const CampusAuthException(CampusAuthIssue.credentials);
    }
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }

  Future<bool> _acceptLogin(CampusHttpPage page) async {
    if (page.gatewayAccessToken != null) {
      http.acceptGatewaySession(page);
      final state = await CampusGateway(http).probe(vpnHandshake: true);
      if (state == CampusGatewayStatus.active) {
        return true;
      }
      if (state == CampusGatewayStatus.expired) {
        http.forgetVpnSession();
        throw const CampusAuthException(CampusAuthIssue.expired);
      }
      throw const CampusRequestException(CampusRequestFailure.network);
    }
    final atGateway =
        page.status == 200 &&
        page.uri.host == CampusHttp.vpnHost &&
        (page.uri.path == '/enclient/' || page.uri.path == '/enclient');
    if (!atGateway ||
        await CampusGateway(http).probe(vpnHandshake: true) !=
            CampusGatewayStatus.active) {
      return false;
    }
    return true;
  }

  Future<CampusHttpPage> _continue(CampusHttpPage initial) async {
    var page = initial;
    for (var attempt = 0; attempt < 3; attempt++) {
      final proxied = _isProxiedAuth(page.uri);
      if ((page.uri.host != CampusHttp.authHost && !proxied) ||
          page.gatewayAccessToken != null ||
          page.status != 200) {
        return page;
      }
      final document = campusDocument(page);
      _checkProfile(page, document);
      final form = document.querySelector('form#continue');
      if (form == null) return page;
      final destination = page.uri.resolve(form.attributes['action'] ?? '');
      final allowedPath = proxied
          ? '${CampusVpnSite.auth.root}/authserver/'
          : '/authserver/';
      if (!CampusHttp.isAllowed(destination) ||
          destination.host != page.uri.host ||
          !destination.path.startsWith(allowedPath)) {
        throw const CampusRequestException(CampusRequestFailure.unsafeAddress);
      }
      final inputs = form.querySelectorAll('input[type="hidden"][name]');
      if (inputs.length > 12) {
        throw const CampusRequestException(CampusRequestFailure.malformed);
      }
      final values = {
        for (final field in inputs)
          field.attributes['name']!: field.attributes['value'] ?? '',
      };
      final post = form.attributes['method']?.toLowerCase() == 'post';
      page = await _request(
        post
            ? destination
            : destination.replace(
                queryParameters: {...destination.queryParameters, ...values},
              ),
        form: post ? values : null,
      );
    }
    throw const CampusRequestException(CampusRequestFailure.redirect);
  }

  static void _checkProfile(CampusHttpPage page, Document document) {
    if (page.uri.path.toLowerCase().contains('improveuserinfo') ||
        (document.querySelector('title')?.text.contains('完善资料') ?? false)) {
      throw const CampusAuthException(CampusAuthIssue.profile);
    }
  }

  static Future<String> _encrypt(
    String password,
    String salt,
    Random? randomSource,
  ) async {
    final random = randomSource ?? Random.secure();
    List<int> randomAscii(int length) => List.generate(
      length,
      (_) => _aesChars.codeUnitAt(random.nextInt(_aesChars.length)),
    );
    // Matches CSUST CAS encrypt.js: 64-char ASCII prefix + 16-char ASCII IV.
    final padding = randomAscii(64);
    final iv = randomAscii(16);
    final cipher = AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty);
    final encrypted = await cipher.encrypt(
      [...padding, ...utf8.encode(password)],
      secretKey: SecretKey(utf8.encode(salt.trim()).take(16).toList()),
      nonce: iv,
    );
    return base64Encode(encrypted.cipherText);
  }
}

enum CampusGatewayStatus { active, expired, uncertain }

class CampusGateway {
  const CampusGateway(this.http);
  final CampusHttp http;

  Future<CampusGatewayStatus> probe({bool vpnHandshake = false}) async {
    final uri = Uri.https(CampusHttp.vpnHost, '/enclient/api/users/info');
    try {
      final page = await http.request(uri, vpnHandshake: vpnHandshake);
      if (page.status == 401 ||
          page.status == 403 ||
          CampusAuth.isLoginEndpoint(page.uri) ||
          (page.uri.host == CampusHttp.vpnHost &&
              (page.uri.path == '/enclient' ||
                  page.uri.path == '/enclient/'))) {
        return CampusGatewayStatus.expired;
      }
      if (page.status != 200 || page.uri != uri) {
        return CampusGatewayStatus.uncertain;
      }
      final document = campusJson(page);
      final code = document['code']?.toString();
      if (code == '3010' || code == '401' || code == '403') {
        return CampusGatewayStatus.expired;
      }
      if (code == '200' || code == '0' || document['success'] == true) {
        return CampusGatewayStatus.active;
      }
      return CampusGatewayStatus.uncertain;
    } on CampusRequestException {
      return CampusGatewayStatus.uncertain;
    }
  }
}
