import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:html/dom.dart';

import 'campus_http.dart';
import 'campus_markup.dart';

enum CampusAuthIssue {
  credentials,
  captcha,
  profile,
  expired,
  platformPassword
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
      this.studentId, this.captcha, this._fields, this._salt);
  final String studentId;
  final Uint8List? captcha;
  final Map<String, String> _fields;
  final String _salt;
}

class CampusAuth {
  const CampusAuth(this.http);

  final CampusHttp http;
  static final _gatewayCallback =
      Uri.https(CampusHttp.vpnHost, '/enclient/api/users/auth/cas/callback');
  static final _login = Uri.https(CampusHttp.authHost, '/authserver/login',
      {'service': _gatewayCallback.toString()});

  Future<CampusLoginChallenge?> begin(String studentId) async {
    final page = await _continue(await http.request(_login));
    if (await _acceptLogin(page)) return null;
    final document = campusDocument(page);
    _checkProfile(page, document);
    final form = document
        .querySelectorAll('form')
        .where((element) =>
            element.querySelector('input[name="execution"]') != null)
        .firstOrNull;
    final execution =
        form?.querySelector('input[name="execution"]')?.attributes['value'];
    final salt = document
        .querySelector('input#pwdEncryptSalt, input[name="pwdEncryptSalt"]')
        ?.attributes['value'];
    if (execution == null ||
        execution.isEmpty ||
        salt == null ||
        utf8.encode(salt).length < 16) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    final captchaReply = await http.request(Uri.https(CampusHttp.authHost,
        '/authserver/checkNeedCaptcha.htl', {'username': studentId}));
    final check = campusJson(captchaReply)['isNeed'];
    if (check is! bool) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    final Uint8List? captcha;
    if (check) {
      final image = await http.request(Uri.https(
          CampusHttp.authHost,
          '/authserver/getCaptcha.htl',
          {'_': DateTime.now().millisecondsSinceEpoch.toString()}));
      if (image.status != 200 ||
          image.bytes.isEmpty ||
          image.bytes.length > 512 * 1024) {
        throw const CampusAuthException(CampusAuthIssue.captcha);
      }
      captcha = image.bytes;
    } else {
      captcha = null;
    }
    return CampusLoginChallenge._(
        studentId,
        captcha,
        {
          'execution': execution,
          '_eventId': 'submit',
          'cllt': 'userNameLogin',
          'dllt': 'generalLogin',
          'lt': form?.querySelector('input[name="lt"]')?.attributes['value'] ??
              '',
        },
        salt);
  }

  Future<void> signIn(
      CampusLoginChallenge challenge, String password, String captcha) async {
    if (challenge.captcha != null && captcha.trim().isEmpty) {
      throw const CampusAuthException(CampusAuthIssue.captcha);
    }
    final page = await _continue(await http.request(_login, form: {
      ...challenge._fields,
      'username': challenge.studentId,
      'password': await _encrypt(password, challenge._salt),
      'captcha': captcha.trim(),
    }));
    if (await _acceptLogin(page)) return;
    if (page.uri.host == CampusHttp.authHost && page.status == 401) {
      throw const CampusAuthException(CampusAuthIssue.credentials);
    }
    final document = campusDocument(page);
    _checkProfile(page, document);
    final failure =
        document.querySelector('#showErrorTip, #msg')?.text.trim() ?? '';
    if (failure.contains('验证码')) {
      throw const CampusAuthException(CampusAuthIssue.captcha);
    }
    if (failure.contains('密码') ||
        failure.contains('用户名') ||
        failure.contains('账号')) {
      throw const CampusAuthException(CampusAuthIssue.credentials);
    }
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }

  Future<bool> _acceptLogin(CampusHttpPage page) async {
    if (page.gatewayAccessToken != null) {
      http.acceptGatewaySession(page);
      final state = await CampusGateway(http).probe();
      if (state == CampusGatewayStatus.active) {
        await _openProxySession();
        return true;
      }
      if (state == CampusGatewayStatus.expired) {
        http.forgetVpnSession();
        throw const CampusAuthException(CampusAuthIssue.expired);
      }
      throw const CampusRequestException(CampusRequestFailure.network);
    }
    final atGateway = page.status == 200 &&
        page.uri.host == CampusHttp.vpnHost &&
        (page.uri.path == '/enclient/' || page.uri.path == '/enclient');
    if (!atGateway ||
        await CampusGateway(http).probe() != CampusGatewayStatus.active) {
      return false;
    }
    await _openProxySession();
    return true;
  }

  Future<void> _openProxySession() async {
    final result = await _continue(await http.request(Uri.https(
      CampusHttp.vpnHost,
      '/enclient/api/users/admin/custom/page/login/sso/cas',
    )));
    if (result.status != 200 ||
        result.uri.host != CampusHttp.vpnHost ||
        !result.uri.path.startsWith('${CampusVpnSite.hall.root}/')) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
  }

  Future<CampusHttpPage> _continue(CampusHttpPage initial) async {
    var page = initial;
    for (var attempt = 0; attempt < 3; attempt++) {
      final proxied = page.uri.host == CampusHttp.vpnHost &&
          page.uri.path.startsWith('${CampusVpnSite.auth.root}/');
      if ((page.uri.host != CampusHttp.authHost && !proxied) ||
          page.gatewayAccessToken != null) {
        return page;
      }
      final document = campusDocument(page);
      _checkProfile(page, document);
      final form = document.querySelector('form#continue');
      if (form == null) return page;
      final destination = page.uri.resolve(form.attributes['action'] ?? '');
      final allowedPath =
          proxied ? '${CampusVpnSite.auth.root}/authserver/' : '/authserver/';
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
      page = await http.request(
        post
            ? destination
            : destination.replace(
                queryParameters: {...destination.queryParameters, ...values}),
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

  static Future<String> _encrypt(String password, String salt) async {
    final random = Random.secure();
    // CAS ignores the first four blocks. They carry random padding per login.
    final padding = List.generate(64, (_) => 48 + random.nextInt(10));
    final cipher = AesCbc.with128bits(macAlgorithm: MacAlgorithm.empty);
    final encrypted = await cipher.encrypt(
      [...padding, ...utf8.encode(password)],
      secretKey: SecretKey(utf8.encode(salt).take(16).toList()),
      nonce: cipher.newNonce(),
    );
    return base64Encode(encrypted.cipherText);
  }
}

enum CampusGatewayStatus { active, expired, uncertain }

class CampusGateway {
  const CampusGateway(this.http);
  final CampusHttp http;

  Future<CampusGatewayStatus> probe() async {
    final uri = Uri.https(CampusHttp.vpnHost, '/enclient/api/users/info');
    try {
      final page = await http.request(uri);
      if (page.status == 401 ||
          page.status == 403 ||
          (page.uri.host == CampusHttp.authHost &&
              page.uri.path == '/authserver/login') ||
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
