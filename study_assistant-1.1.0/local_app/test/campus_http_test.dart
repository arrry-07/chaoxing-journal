import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_http.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_auth.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_card_api.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_education_api.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_physics_api.dart';
import 'package:study_assistant_mobile/src/models/campus/campus_data.dart';

class _FixtureAdapter implements HttpClientAdapter {
  _FixtureAdapter(this.replies);
  final List<ResponseBody> replies;
  final List<RequestOptions> seen = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen.add(options);
    return replies.removeAt(0);
  }

  @override
  void close({bool force = false}) {}
}

class _RoutingAdapter implements HttpClientAdapter {
  _RoutingAdapter(this.reply);
  final ResponseBody Function(RequestOptions) reply;
  final seen = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen.add(options);
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _reply(int status,
        {String? location, List<String> cookies = const []}) =>
    ResponseBody.fromString('fixture', status, headers: {
      if (location != null) 'location': [location],
      if (cookies.isNotEmpty) 'set-cookie': cookies,
    });

void main() {
  test('a fresh gateway callback replaces the previous active token', () async {
    final adapter = _FixtureAdapter([
      _reply(200, cookies: ['access_token=old; Path=/']),
      _reply(302, location: '/enclient/#accessToken=fresh'),
      ResponseBody.fromString('{"code":0}', 200),
    ]);
    final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
    final callback = Uri.https(CampusHttp.vpnHost, '/enclient/');
    await client.request(callback);
    client.acceptGatewaySession(await client.request(callback));
    expect(await CampusGateway(client).probe(), CampusGatewayStatus.active);
    expect(adapter.seen.last.headers['cookie'], 'access_token=fresh');
  });

  test('gateway renewal opens the proxy CAS session before education SSO',
      () async {
    final auth = Uri.https(CampusHttp.authHost, '/authserver/login');
    final proxyCas = CampusVpnSite.auth.uri('/authserver/login');
    final hall = CampusVpnSite.hall.uri('/index.html');
    final education = CampusVpnSite.education.uri('/sso.jsp');
    final adapter = _FixtureAdapter([
      _reply(302,
          location: 'https://vpn.csust.edu.cn/enclient/#accessToken=fresh'),
      ResponseBody.fromString('{"code":0}', 200),
      _reply(302, location: proxyCas.toString()),
      _reply(302, location: hall.toString(), cookies: [
        'CASTGC=fixture; Path=${CampusVpnSite.auth.root}/authserver/',
      ]),
      _reply(200),
      _reply(302, location: proxyCas.toString()),
      _reply(200),
      _reply(302, location: education.toString()),
      _reply(200),
      ResponseBody.fromString(
          '<table id="dataList"><tr><th>考试</th></tr></table>', 200),
    ]);
    final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
    expect(await CampusAuth(client).begin('synthetic'), isNull);
    await CampusEducationApi(client).exams(semester: '2026-2027-1');
    expect(adapter.seen.first.uri.host, auth.host);
    final handshake = adapter.seen.singleWhere((request) =>
        request.uri.queryParameters['service'] ==
        'http://xk.csust.edu.cn/sso.jsp');
    expect(handshake.uri.scheme, 'https');
    expect(handshake.uri.path, proxyCas.path);
    expect(handshake.headers['cookie'], contains('CASTGC=fixture'));
  });

  test('campus card uses distinct clients and renews a stale token once',
      () async {
    final accessHeader = 'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
    final chargeHeader =
        'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
    final unrelatedHeader =
        'Basic ${base64Encode(utf8.encode('fixture-attendance'))}';
    var tokenRequests = 0;
    var chargeRequests = 0;
    final adapter = _RoutingAdapter((request) {
      switch (request.uri.path) {
        case '/plat/':
          if (request.uri.queryParameters.containsKey('ticket')) {
            return _reply(200);
          }
          return ResponseBody.fromString(
              '<script src="/plat/js/app.a123.js"></script>', 200);
        case '/plat/js/app.a123.js':
          return ResponseBody.fromString(
            'url:e.\$configs.base+"/berserker-auth/oauth/token",'
            'headers:{Authorization:"$accessHeader"}',
            200,
          );
        case '/charge-app/':
          return ResponseBody.fromString(
              '<script src="./static/js/app.1c8252c4.js"></script>', 200);
        case '/charge-app/static/js/app.1c8252c4.js':
          return ResponseBody.fromString(
            '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
            'e.headers["synjones-auth"]="bearer "+se.state.token,'
            '"getThirdData"!==t[t.length-1]||(e.headers["Content-Type"]='
            '"application/x-www-form-urlencoded")):"attendance"===Uo?('
            'e.headers.Authorization="$unrelatedHeader")',
            200,
          );
        case '/berserker-auth/cas/login/wisedu':
          return _reply(302, location: '/plat/?ticket=ST-fixture%252B1');
        case '/berserker-auth/oauth/token':
          tokenRequests++;
          expect(request.headers['authorization'], accessHeader);
          expect(request.data, containsPair('username', 'ST-fixture+1'));
          return ResponseBody.fromString(
              '{"access_token":"ticket-$tokenRequests"}', 200);
        case '/charge/feeitem/getThirdData':
          chargeRequests++;
          expect(request.headers['authorization'], chargeHeader);
          expect(request.headers['synjones-auth'],
              'bearer ticket-$chargeRequests');
          return ResponseBody.fromString(
              chargeRequests == 1
                  ? '{"code":"400"}'
                  : '{"code":0,"map":{"data":[{"name":"合成楼栋","value":"a"}]}}',
              200);
      }
      throw StateError('unexpected fixture endpoint');
    });
    final card =
        CampusCardApi(CampusHttp(dio: Dio()..httpClientAdapter = adapter));
    expect(await card.buildings(CampusCardSite.yuntang),
        [(id: 'a', label: '合成楼栋')]);
    expect(tokenRequests, 2);
    expect(chargeRequests, 2);
  });

  test('campus card treats 500 missing-user reply as an expired token once',
      () async {
    final accessHeader = 'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
    final chargeHeader =
        'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
    var chargeRequests = 0;
    final adapter = _RoutingAdapter((request) {
      switch (request.uri.path) {
        case '/plat/':
          if (request.uri.queryParameters.containsKey('ticket')) {
            return _reply(200);
          }
          return ResponseBody.fromString(
              '<script src="/plat/js/app.a123.js"></script>', 200);
        case '/plat/js/app.a123.js':
          return ResponseBody.fromString(
            '"/berserker-auth/oauth/token" Authorization:"$accessHeader"',
            200,
          );
        case '/charge-app/':
          return ResponseBody.fromString(
              '<script src="./static/js/app.99ff.js"></script>', 200);
        case '/charge-app/static/js/app.99ff.js':
          return ResponseBody.fromString(
            '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
            '"getThirdData"!==t[t.length-1])',
            200,
          );
        case '/berserker-auth/cas/login/wisedu':
          return _reply(302, location: '/plat/?ticket=ST-fixture');
        case '/berserker-auth/oauth/token':
          return ResponseBody.fromString('{"access_token":"fresh-tok"}', 200);
        case '/charge/feeitem/getThirdData':
          chargeRequests++;
          return ResponseBody.fromString(
              chargeRequests == 1
                  ? '{"msg":"未获取到用户信息","code":500}'
                  : '{"code":200,"map":{"data":[{"name":"合成房间","value":"r1"}]}}',
              200);
      }
      throw StateError('unexpected fixture endpoint');
    });
    final card =
        CampusCardApi(CampusHttp(dio: Dio()..httpClientAdapter = adapter));
    expect(await card.rooms(CampusCardSite.yuntang, 'b1'),
        [(id: 'r1', label: '合成房间')]);
    expect(chargeRequests, 2);
  });

  test('only a clear gateway expiry can drop the session', () async {
    for (final (status, body, expected) in [
      (500, '<html>gateway</html>', CampusGatewayStatus.uncertain),
      (200, '{"code":401}', CampusGatewayStatus.expired),
      (200, '{"code":"3010","message":"会话已过期"}', CampusGatewayStatus.expired),
      (
        200,
        '{"code":"200","data":{"name":"fixture"}}',
        CampusGatewayStatus.active
      ),
      (200, '{"code":0,"data":{"name":"fixture"}}', CampusGatewayStatus.active),
    ]) {
      final adapter = _FixtureAdapter([ResponseBody.fromString(body, status)]);
      final result = await CampusGateway(
              CampusHttp(dio: Dio()..httpClientAdapter = adapter))
          .probe();
      expect(result, expected);
    }
  });

  test('physics reads all schedule pages and refuses a malformed second page',
      () async {
    for (final failure in [false, true]) {
      String table(String values) =>
          '<table id="gvList"><tr><th>编号</th></tr>$values</table>';
      String experiment(String id, String name) =>
          '<tr><td>$id</td><td>$name</td><td>1</td><td>老师</td><td>地点</td>'
          '<td>2026-12-08 09:00~11:00</td><td>2</td><td>14周</td></tr>';
      final adapter = _RoutingAdapter((request) {
        final page = request.uri.pathSegments.last;
        final body = switch (page) {
          'info' => '{"code":0,"data":{"name":"fixture"}}',
          'Index.aspx' => '<html>实验主页</html>',
          'login.aspx' => 'true',
          'myalltasklist.aspx' when request.method == 'POST' =>
            failure ? '<html>异常页</html>' : table(experiment('2', '第二页实验')),
          'myalltasklist.aspx' =>
            '<input type="hidden" name="__VIEWSTATE" value="fixture-view">'
                '${table(experiment('1', '第一页实验'))}'
                '''<div id="pager1"><a href="javascript:__doPostBack('pager1','2')">2</a></div>''',
          'choosecourse.aspx' => '<p>应选：2 已选：1</p>'
              '<table class="grid"><tr><th>项目编号</th><th>项目名称</th></tr></table>'
              '<table class="grid"><tr><td>暂无记录</td></tr></table>',
          'GeneralCourseScore.aspx' => table('<tr><td>暂无记录</td></tr>'),
          _ => throw StateError('unexpected fixture endpoint'),
        };
        return ResponseBody.fromString(body, 200);
      });
      final api =
          CampusPhysicsApi(CampusHttp(dio: Dio()..httpClientAdapter = adapter));
      final read = api.read(
        const CampusCredentials(studentId: 'fixture01', password: 'fixture'),
        reconnectGateway: () async => fail('unexpected gateway renew'),
      );
      if (failure) {
        await expectLater(read, throwsA(isA<CampusRequestException>()));
      } else {
        expect((await read).entries.map((e) => e.title), ['第一页实验', '第二页实验']);
      }
      final posted = adapter.seen.singleWhere((r) =>
          r.method == 'POST' && r.uri.path.endsWith('myalltasklist.aspx'));
      expect(posted.data, containsPair('__VIEWSTATE', 'fixture-view'));
      expect(posted.data, containsPair('__EVENTTARGET', 'pager1'));
      expect(posted.data, containsPair('__EVENTARGUMENT', '2'));
    }
  });
  test(
      'relative redirects collect every cookie and a validated gateway fragment',
      () async {
    final adapter = _FixtureAdapter([
      _reply(302,
          location: 'login/confirm',
          cookies: ['a=one; Path=/', 'b=two; Path=/']),
      _reply(303,
          location: 'https://vpn.csust.edu.cn/enclient/#accessToken=example'),
    ]);
    final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
    final result = await client.request(
      Uri.https('authserver.csust.edu.cn', '/authserver/login'),
      form: {'username': 'fixture'},
    );
    expect(adapter.seen.map((request) => request.method), ['POST', 'GET']);
    expect(adapter.seen.last.headers['cookie'], 'a=one; b=two');
    expect(adapter.seen.every((request) => !request.followRedirects), isTrue);
    expect(result.gatewayAccessToken, 'example');
  });

  test(
      'rejects plaintext, foreign domains and cross-host redirects with a body',
      () async {
    final uri = Uri.https('authserver.csust.edu.cn', '/authserver/login');
    for (final location in [
      'http://authserver.csust.edu.cn/authserver/login',
      'https://authserver.csust.edu.cn.invalid/authserver/login',
      'https://vpn.csust.edu.cn/enclient/',
    ]) {
      final adapter = _FixtureAdapter([_reply(307, location: location)]);
      final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
      await expectLater(client.request(uri, form: {'password': 'fixture'}),
          throwsA(isA<CampusRequestException>()));
      expect(adapter.seen, hasLength(1));
    }
  });
}
