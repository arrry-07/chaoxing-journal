import 'dart:async';

import 'package:html/parser.dart' as html;

import 'package:journal_core/journal_core.dart';
import 'campus_auth.dart';
import 'campus_http.dart';
import 'campus_markup.dart';

class CampusCardApi {
  CampusCardApi(this.http);
  final CampusHttp http;
  static const _malformed = CampusRequestException(
    CampusRequestFailure.malformed,
  );
  String? _token;
  static const _tokenPath = '/berserker-auth/oauth/token';
  static const _chargePath = '/charge/feeitem/getThirdData';
  static const _platPath = '/plat/';
  static const _chargeAppPath = '/charge-app/';
  static final _platScriptPath = RegExp(r'^/plat/js/app\.[a-f0-9]+\.js$');
  static final _chargeScriptPath = RegExp(
    r'^/charge-app/static/js/app\.[a-f0-9]+\.js$',
  );
  final _scripts = <String, String>{};
  final _scriptFlights = <String, Future<String>>{};

  Future<List<CampusCardOption>> buildings(CampusCardSite site) async =>
      _options(await _query(site, 'select', '1'));

  Future<List<CampusCardOption>> rooms(
    CampusCardSite site,
    String building,
  ) async => _options(await _query(site, 'select', '2', building: building));

  Future<CampusDataset> electricity(CampusDorm dorm) async {
    final json = await _query(
      dorm.site,
      'IEC',
      '3',
      building: dorm.building.id,
      room: dorm.room.id,
    );
    return CampusDataset(
      entries: [
        CampusEntry(
          id: AccountIdentity.hash(
            '${dorm.site.id}/${dorm.building.id}/${dorm.room.id}',
          ).substring(0, 32),
          title: '${dorm.building.label} ${dorm.room.label}',
          subtitle: '${readElectricity(json).toStringAsFixed(2)} 度',
          details: {'校区': dorm.site.label},
        ),
      ],
    );
  }

  static double readElectricity(Map<String, dynamic> json) {
    final data = _payload(json);
    if (data is! Map) throw _malformed;
    final all = double.tryParse('${data['allAmp']}');
    final used = double.tryParse('${data['usedAmp']}');
    if (all == null ||
        used == null ||
        !all.isFinite ||
        !used.isFinite ||
        all < 0 ||
        used < 0) {
      throw _malformed;
    }
    return all - used;
  }

  static List<CampusCardOption> _options(Map<String, dynamic> json) {
    final data = _payload(json);
    if (data is! List || data.length > 1000) throw _malformed;
    final seen = <String>{};
    return data.map((item) {
      if (item is! Map || item['name'] is! String || item['value'] is! String) {
        throw _malformed;
      }
      final id = (item['value'] as String).trim();
      final label = (item['name'] as String).trim();
      if (label.isEmpty ||
          id.isEmpty ||
          id.length > 128 ||
          RegExp(r'[\x00-\x1F\x7F]').hasMatch(id) ||
          !seen.add(id)) {
        throw _malformed;
      }
      return (id: id, label: label);
    }).toList();
  }

  static Object? _payload(Map<String, dynamic> json) {
    final inner = json['map'];
    if (inner is! Map || !inner.containsKey('data')) throw _malformed;
    return inner['data'];
  }

  Future<Map<String, dynamic>> _query(
    CampusCardSite site,
    String type,
    String level, {
    String? building,
    String? room,
  }) async {
    final authorization = readChargeAuthorization(
      await _publicScript(_chargeAppPath, _chargeScriptPath),
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = _token ??= await _getToken();
      final page = await http.request(
        Uri.https(CampusHttp.cardHost, _chargePath),
        campusCardAuthorization: authorization,
        campusCardToken: 'bearer $token',
        form: {
          'feeitemid': site.feeItem,
          'type': type,
          'level': level,
          'xiaoqu_id': site.id,
          if (building != null) 'loudong_id': building,
          if (room != null) 'room_id': room,
        },
      );
      _checkHost(page);
      if (page.status != 401 && page.status != 403) {
        final json = campusJson(page);
        final code = json['code']?.toString();
        final missingUser =
            code == '500' &&
            '${json['msg'] ?? ''}${json['message'] ?? ''}'.contains('未获取到用户信息');
        if (!const {'400', '401', '403'}.contains(code) && !missingUser) {
          return json;
        }
      }
      if (_token == token) _token = null;
    }
    throw const CampusAuthException(CampusAuthIssue.expired);
  }

  Future<String> _getToken() async {
    final authorization = readClientAuthorization(
      await _publicScript(_platPath, _platScriptPath),
    );
    final callback = Uri.https(CampusHttp.cardHost, '/plat/', {
      'name': 'loginTransit',
    });
    final login = await http.request(
      CampusVpnSite.card.uri('/berserker-auth/cas/login/wisedu', {
        'targetUrl': callback.toString(),
      }),
    );
    final onVpnCard =
        login.uri.host == CampusHttp.vpnHost &&
        login.uri.path.startsWith('${CampusVpnSite.card.root}/');
    final onDirectCard = login.uri.host == CampusHttp.cardHost;
    if (!onVpnCard && !onDirectCard) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    final onPlat = onVpnCard
        ? login.uri.path.startsWith('${CampusVpnSite.card.root}/plat/')
        : login.uri.path.startsWith('/plat/');
    final encoded = login.uri.queryParameters['ticket'];
    if (!onPlat ||
        encoded == null ||
        encoded.isEmpty ||
        encoded.length > 4096) {
      throw _malformed;
    }
    final String ticket;
    try {
      ticket = Uri.decodeComponent(encoded);
    } on FormatException {
      throw _malformed;
    }
    final reply = await http.request(
      Uri.https(CampusHttp.cardHost, _tokenPath),
      campusCardAuthorization: authorization,
      form: {
        'username': ticket,
        'password': ticket,
        'grant_type': 'password',
        'scope': 'all',
        'loginFrom': 'h5',
        'logintype': 'sso',
        'device_token': 'h5',
        'synAccessSource': 'h5',
      },
    );
    _checkHost(reply);
    final token = campusJson(reply)['access_token'];
    if (token is! String ||
        token.isEmpty ||
        token.length > 8192 ||
        !RegExp(r'^[A-Za-z0-9._~+/%=-]+$').hasMatch(token)) {
      throw _malformed;
    }
    return token;
  }

  static void _checkHost(CampusHttpPage page) {
    if (page.uri.host != CampusHttp.cardHost) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
  }

  Future<String> _publicScript(String entryPath, RegExp scriptPath) async {
    if (_scripts[entryPath] case final cached?) return cached;
    final flight = _scriptFlights.putIfAbsent(
      entryPath,
      () => _readPublicScript(entryPath, scriptPath),
    );
    try {
      return _scripts[entryPath] = await flight;
    } finally {
      if (identical(flight, _scriptFlights[entryPath])) {
        unawaited(_scriptFlights.remove(entryPath));
      }
    }
  }

  Future<String> _readPublicScript(String entryPath, RegExp scriptPath) async {
    // The official campus-card web apps (/plat/ and /charge-app/) publish their
    // public client OAuth headers in fingerprinted bundles. Read the literal
    // without executing any site JavaScript.
    final home = await http.request(Uri.https(CampusHttp.cardHost, entryPath));
    _checkHost(home);
    final scripts = html
        .parse(campusText(home))
        .querySelectorAll('script[src]');
    for (final element in scripts) {
      final src = element.attributes['src'];
      if (src == null || src.isEmpty) continue;
      final target = home.uri.resolve(src);
      if (target.host != CampusHttp.cardHost ||
          !CampusHttp.isAllowed(target) ||
          target.hasQuery ||
          target.hasFragment ||
          !scriptPath.hasMatch(target.path)) {
        continue;
      }
      final script = await http.request(target);
      if (script.uri != target) throw _malformed;
      return campusText(script);
    }
    throw const CampusRequestException(CampusRequestFailure.configuration);
  }

  static final _authorizationLiteral = RegExp(
    r'''(?:headers\.(?:Authorization|authorization)|headers\[["'][Aa]uthorization["']\]|[Aa]uthorization["']?)\s*[:=]\s*["'](Basic [A-Za-z0-9+/]{8,160}={0,2})["']''',
  );

  static String readClientAuthorization(String source) =>
      _readAuthorization(source, _tokenPath);

  static String readChargeAuthorization(String source) {
    final payStart = RegExp(
      r'''(?:["']pay["']\s*===\s*[A-Za-z_$][\w$]*|[A-Za-z_$][\w$]*\s*===\s*["']pay["'])\s*\?\s*\(''',
    );
    final branches = <String>[];
    for (final match in payStart.allMatches(source)) {
      final branch = _balancedParenthesized(source, match.end - 1);
      if (branch != null && branch.contains('getThirdData')) {
        branches.add(branch);
      }
    }
    if (branches.isEmpty) {
      throw const CampusRequestException(CampusRequestFailure.configuration);
    }
    final values = {
      for (final branch in branches)
        for (final match in _authorizationLiteral.allMatches(branch)) match[1]!,
    };
    if (values.length != 1) throw _malformed;
    return values.single;
  }

  static String? _balancedParenthesized(String source, int openIndex) {
    if (openIndex < 0 ||
        openIndex >= source.length ||
        source.codeUnitAt(openIndex) != 0x28 /* ( */ ) {
      return null;
    }
    final limit = (openIndex + 1200).clamp(0, source.length);
    var depth = 0;
    int? quote;
    var escaped = false;
    for (var i = openIndex; i < limit; i++) {
      final code = source.codeUnitAt(i);
      if (quote != null) {
        if (escaped) {
          escaped = false;
        } else if (code == 0x5c /* \ */ ) {
          escaped = true;
        } else if (code == quote) {
          quote = null;
        }
        continue;
      }
      if (code == 0x22 /* " */ || code == 0x27 /* ' */ ) {
        quote = code;
      } else if (code == 0x28 /* ( */ ) {
        depth++;
      } else if (code == 0x29 /* ) */ ) {
        depth--;
        if (depth == 0) {
          return source.substring(openIndex + 1, i);
        }
      }
    }
    return null;
  }

  static String _readAuthorization(String source, String path) {
    final endpoint = source.indexOf(path);
    if (endpoint < 0) {
      throw const CampusRequestException(CampusRequestFailure.configuration);
    }
    final otherPath = path == _tokenPath ? _chargePath : _tokenPath;
    final otherEndpoint = source.indexOf(otherPath);
    final lower = (endpoint - 900).clamp(0, source.length);
    final upper = (endpoint + 900).clamp(0, source.length);
    final bounds = source.substring(
      otherEndpoint >= lower && otherEndpoint < endpoint
          ? (endpoint + otherEndpoint) ~/ 2
          : lower,
      otherEndpoint > endpoint && otherEndpoint < upper
          ? (endpoint + otherEndpoint) ~/ 2
          : upper,
    );
    final values = _authorizationLiteral
        .allMatches(bounds)
        .map((value) => value[1]!)
        .toSet();
    if (values.length != 1) throw _malformed;
    return values.single;
  }
}
