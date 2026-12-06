import 'package:html/parser.dart' as html;

import '../../models/account_identity.dart';
import '../../models/campus/campus_data.dart';
import 'campus_auth.dart';
import 'campus_http.dart';
import 'campus_markup.dart';

class CampusCardApi {
  CampusCardApi(this.http);
  final CampusHttp http;
  static const _malformed =
      CampusRequestException(CampusRequestFailure.malformed);
  String? _token;
  String? _authorization;

  Future<List<CampusCardOption>> buildings(CampusCardSite site) async =>
      _options(await _query(site, 'select', '1'));

  Future<List<CampusCardOption>> rooms(
          CampusCardSite site, String building) async =>
      _options(await _query(site, 'select', '2', building: building));

  Future<CampusDataset> electricity(CampusDorm dorm) async {
    final json = await _query(dorm.site, 'IEC', '3',
        building: dorm.building.id, room: dorm.room.id);
    return CampusDataset(entries: [
      CampusEntry(
        id: AccountIdentity.hash(
                '${dorm.site.id}/${dorm.building.id}/${dorm.room.id}')
            .substring(0, 32),
        title: '${dorm.building.label} ${dorm.room.label}',
        subtitle: '${readElectricity(json).toStringAsFixed(2)} 度',
        details: {'校区': dorm.site.label},
      )
    ]);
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
      final id = item['value'] as String;
      final label = (item['name'] as String).trim();
      if (label.isEmpty ||
          !RegExp(r'^[A-Za-z0-9_-]{1,36}$').hasMatch(id) ||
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
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = _token ??= await _getToken();
      final page = await http.request(
          Uri.https(CampusHttp.cardHost, '/charge/feeitem/getThirdData'),
          campusCardAuthorization: _authorization,
          campusCardToken: 'bearer $token',
          form: {
            'feeitemid': site.feeItem,
            'type': type,
            'level': level,
            'xiaoqu_id': site.id,
            if (building != null) 'loudong_id': building,
            if (room != null) 'room_id': room,
          });
      _checkHost(page);
      if (page.status != 401 && page.status != 403) {
        final json = campusJson(page);
        if (json['code'] != 401 && json['code'] != 403) return json;
      }
      _token = null;
    }
    throw const CampusAuthException(CampusAuthIssue.expired);
  }

  Future<String> _getToken() async {
    final authorization =
        _authorization ??= await _readPublicClientAuthorization();
    final callback =
        Uri.https(CampusHttp.cardHost, '/plat/', {'name': 'loginTransit'});
    final login = await http.request(Uri.https(
        CampusHttp.cardHost,
        '/berserker-auth/cas/login/wisedu',
        {'targetUrl': callback.toString()}));
    _checkHost(login);
    final ticket = login.uri.queryParameters['ticket'];
    if (!login.uri.path.startsWith('/plat/') ||
        ticket == null ||
        ticket.isEmpty ||
        ticket.length > 4096) {
      throw _malformed;
    }
    final reply = await http.request(
        Uri.https(CampusHttp.cardHost, '/berserker-auth/oauth/token'),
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
        });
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

  Future<String> _readPublicClientAuthorization() async {
    // The official campus-card site publishes its web client's OAuth metadata.
    // Read the literal without executing the site's JavaScript.
    final home = await http.request(Uri.https(CampusHttp.cardHost, '/plat/'));
    _checkHost(home);
    final scripts =
        html.parse(campusText(home)).querySelectorAll('script[src]');
    final fingerprintedPath = RegExp(r'^/plat/js/app\.[a-f0-9]+\.js$');
    for (final element in scripts) {
      final target = home.uri.resolve(element.attributes['src']!);
      if (target.host != CampusHttp.cardHost ||
          !CampusHttp.isAllowed(target) ||
          target.hasQuery ||
          target.hasFragment ||
          !fingerprintedPath.hasMatch(target.path)) {
        continue;
      }
      final script = await http.request(target);
      if (script.uri != target) throw _malformed;
      return readClientAuthorization(campusText(script));
    }
    throw const CampusRequestException(CampusRequestFailure.configuration);
  }

  static String readClientAuthorization(String source) {
    final endpoint = source.indexOf('/berserker-auth/oauth/token');
    if (endpoint < 0) throw _malformed;
    final bounds = source.substring(
      (endpoint - 900).clamp(0, source.length),
      (endpoint + 900).clamp(0, source.length),
    );
    final values = RegExp(
            r'''[Aa]uthorization["']?\s*:\s*["'](Basic [A-Za-z0-9+/]{8,160}={0,2})["']''')
        .allMatches(bounds)
        .map((value) => value[1]!)
        .toSet();
    if (values.length != 1) throw _malformed;
    return values.single;
  }
}
