import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:campus_client/campus_client.dart';
import 'package:journal_core/journal_core.dart';

class _FixtureAdapter implements HttpClientAdapter {
  _FixtureAdapter(this.replies);
  final List<ResponseBody> replies;
  final List<RequestOptions> seen = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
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
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(options);
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _reply(
  int status, {
  String? location,
  List<String> cookies = const [],
}) => ResponseBody.fromString(
  'fixture',
  status,
  headers: {
    if (location != null) 'location': [location],
    if (cookies.isNotEmpty) 'set-cookie': cookies,
  },
);

class _SequenceRandom implements Random {
  _SequenceRandom(this._values);
  final List<int> _values;
  var _index = 0;

  @override
  int nextInt(int max) => _values[_index++] % max;

  @override
  bool nextBool() => nextInt(2) == 1;

  @override
  double nextDouble() => 0;
}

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

  test(
    'gateway renewal uses proxied CAS and permits engateway SSO before education',
    () async {
      final ssoEntry = Uri.https(
        CampusHttp.vpnHost,
        '/enclient/api/users/admin/custom/page/login/sso/cas',
      );
      final proxyCas = CampusVpnSite.auth.uri('/authserver/login', {
        'service':
            'https://vpn.csust.edu.cn:443/enclient/api/users/auth/cas/callback',
      });
      final education = CampusVpnSite.education.uri('/sso.jsp');
      final adapter = _FixtureAdapter([
        _reply(302, location: proxyCas.toString()),
        _reply(
          302,
          location: 'https://vpn.csust.edu.cn/enclient/#accessToken=fresh',
          cookies: ['GUESTSESSIONID=fixture; Path=/'],
        ),
        ResponseBody.fromString('{"code":0}', 200),
        _reply(
          302,
          location:
              'https://vpn.csust.edu.cn/enclient/api/users/sso/login?redirectUrl=x',
        ),
        _reply(
          302,
          location:
              'https://vpn.csust.edu.cn/engateway/api/sso/authorized?entoken=t',
        ),
        _reply(302, location: education.toString()),
        _reply(200),
        _reply(302, location: education.toString()),
        _reply(200),
        ResponseBody.fromString(
          '<table id="dataList"><tr><th>考试</th></tr></table>',
          200,
        ),
      ]);
      final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
      expect(await CampusAuth(client).begin('synthetic'), isNull);
      await CampusEducationApi(client).exams(semester: '2026-2027-1');
      expect(adapter.seen.first.uri, ssoEntry);
      expect(
        adapter.seen.any(
          (r) =>
              r.uri.host == CampusHttp.vpnHost &&
              r.uri.path == '/engateway/api/sso/authorized',
        ),
        isTrue,
      );
      final handshake = adapter.seen.singleWhere(
        (request) =>
            request.uri.queryParameters['service'] ==
            'http://xk.csust.edu.cn/sso.jsp',
      );
      expect(handshake.uri.scheme, 'https');
      expect(
        handshake.uri.path,
        CampusVpnSite.auth.uri('/authserver/login').path,
      );
      expect(handshake.headers['cookie'], contains('GUESTSESSIONID=fixture'));
    },
  );

  test(
    'proxied CAS begin rejects non-login same-host path and signIn matches official AES-CBC vector',
    () async {
      final wrongPath = CampusVpnSite.auth.uri('/authserver/other');
      final wrongAdapter = _RoutingAdapter((request) {
        if (request.uri.path ==
            '/enclient/api/users/admin/custom/page/login/sso/cas') {
          return _reply(302, location: wrongPath.toString());
        }
        if (request.uri.path == wrongPath.path) {
          return ResponseBody.fromString(
            '<form id="pwdFromId"><input name="execution" value="bad">'
            '<input id="pwdEncryptSalt" value="0123456789abcdef"></form>',
            200,
          );
        }
        throw StateError('unexpected request: ${request.uri}');
      });
      await expectLater(
        CampusAuth(
          CampusHttp(dio: Dio()..httpClientAdapter = wrongAdapter),
        ).begin('synthetic'),
        throwsA(
          isA<CampusRequestException>().having(
            (e) => e.code,
            'code',
            CampusRequestFailure.unsafeAddress,
          ),
        ),
      );
      expect(wrongAdapter.seen.any((r) => r.method == 'POST'), isFalse);

      // Independent AES-128-CBC PKCS7 golden vector generated outside Dart
      // (Node.js OpenSSL) matching CSUST encrypt.js for key "0123456789abcdef",
      // 64x'A' prefix + "fixture-pwd", and 16x'B' IV.
      const expectedPassword =
          'vCZPP5h7vDdCK9yJlpLyMnEXqmd06GOX2/lHrThhoEFvZaJflhcbP3Y7Ko7Y8/KqoMa3XgmYB/nZCSlmIXD5Xr9dwckF6TXnibRQd34/wA8=';
      List<int> fixedSequence() => [
        ...List.filled(64, 0),
        ...List.filled(16, 1),
      ];

      for (final status in [307, 308]) {
        final proxyCas = CampusVpnSite.auth.uri('/authserver/login', {
          'service':
              'https://vpn.csust.edu.cn:443/enclient/api/users/auth/cas/callback',
        });
        final sameProxyOther = CampusVpnSite.auth.uri('/authserver/other');
        var otherPosts = 0;
        final redirectAdapter = _RoutingAdapter((request) {
          if (request.uri.path ==
              '/enclient/api/users/admin/custom/page/login/sso/cas') {
            return _reply(302, location: proxyCas.toString());
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'GET') {
            return ResponseBody.fromString(
              '<form id="pwdFromId"><input name="execution" value="pwd-exec">'
              '<input id="pwdEncryptSalt" value="0123456789abcdef"></form>',
              200,
            );
          }
          if (request.uri.path ==
              '${CampusVpnSite.auth.root}/authserver/checkNeedCaptcha.htl') {
            return ResponseBody.fromString('{"isNeed":false}', 200);
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'POST') {
            return _reply(status, location: sameProxyOther.toString());
          }
          if (request.uri.path == sameProxyOther.path &&
              request.method == 'POST') {
            otherPosts++;
            return ResponseBody.fromString('leaked', 200);
          }
          throw StateError('unexpected request: ${request.uri}');
        });
        final auth = CampusAuth(
          CampusHttp(dio: Dio()..httpClientAdapter = redirectAdapter),
          random: _SequenceRandom(fixedSequence()),
        );
        final challenge = await auth.begin('synthetic');
        await expectLater(
          auth.signIn(challenge!, 'fixture-pwd', ''),
          throwsA(
            isA<CampusRequestException>().having(
              (e) => e.code,
              'code',
              CampusRequestFailure.redirect,
            ),
          ),
        );
        expect(otherPosts, 0);
      }

      for (final (tip, expectedIssue) in [
        ('用户名或密码有误', CampusAuthIssue.credentials),
        ('验证码错误', CampusAuthIssue.captcha),
        ('', CampusAuthIssue.credentials),
      ]) {
        final proxyCas = CampusVpnSite.auth.uri('/authserver/login', {
          'service':
              'https://vpn.csust.edu.cn:443/enclient/api/users/auth/cas/callback',
        });
        final adapter = _RoutingAdapter((request) {
          if (request.uri.path ==
              '/enclient/api/users/admin/custom/page/login/sso/cas') {
            return _reply(302, location: proxyCas.toString());
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'GET') {
            return ResponseBody.fromString(
              '<form id="loginFromId"><input name="execution" value="wrong-exec"></form>'
              '<form id="pwdFromId"><input name="execution" value="pwd-exec">'
              '<input name="lt" value="pwd-lt">'
              '<input id="pwdEncryptSalt" value="  0123456789abcdef  "></form>',
              200,
            );
          }
          if (request.uri.path ==
              '${CampusVpnSite.auth.root}/authserver/checkNeedCaptcha.htl') {
            return ResponseBody.fromString('{"isNeed":false}', 200);
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'POST') {
            expect(request.data, containsPair('execution', 'pwd-exec'));
            expect(request.data, containsPair('lt', 'pwd-lt'));
            expect(request.data, containsPair('password', expectedPassword));
            return ResponseBody.fromString(
              tip.isEmpty
                  ? '<html>401</html>'
                  : '<span id="showErrorTip">$tip</span>',
              401,
            );
          }
          throw StateError('unexpected request: ${request.uri}');
        });
        final auth = CampusAuth(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
          random: _SequenceRandom(fixedSequence()),
        );
        final challenge = await auth.begin('synthetic');
        expect(challenge, isNotNull);
        await expectLater(
          auth.signIn(challenge!, 'fixture-pwd', ''),
          throwsA(
            isA<CampusAuthException>().having(
              (e) => e.issue,
              'issue',
              expectedIssue,
            ),
          ),
        );
      }
    },
  );

  test(
    'campus card uses WebVPN SSO, distinct clients, and compound dorm IDs',
    () async {
      final accessHeader =
          'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
      final chargeHeader =
          'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
      final unrelatedHeader =
          'Basic ${base64Encode(utf8.encode('fixture-attendance'))}';
      var tokenRequests = 0;
      var chargeRequests = 0;
      final adapter = _RoutingAdapter((request) {
        if (request.uri.host == CampusHttp.vpnHost &&
            request.uri.path ==
                '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu') {
          return _reply(
            302,
            location:
                '${CampusVpnSite.card.root}/plat/?ticket=ST-fixture%252B1',
          );
        }
        if (request.uri.host == CampusHttp.vpnHost &&
            request.uri.path == '${CampusVpnSite.card.root}/plat/') {
          return _reply(200);
        }
        switch (request.uri.path) {
          case '/plat/':
            return ResponseBody.fromString(
              '<script src="/plat/js/app.a123.js"></script>',
              200,
            );
          case '/plat/js/app.a123.js':
            return ResponseBody.fromString(
              'url:e.\$configs.base+"/berserker-auth/oauth/token",'
              'headers:{Authorization:"$accessHeader"}',
              200,
            );
          case '/charge-app/':
            return ResponseBody.fromString(
              '<script src="./static/js/app.1c8252c4.js"></script>',
              200,
            );
          case '/charge-app/static/js/app.1c8252c4.js':
            return ResponseBody.fromString(
              '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
              'e.headers["synjones-auth"]="bearer "+se.state.token,'
              '"getThirdData"!==t[t.length-1]||(e.headers["Content-Type"]='
              '"application/x-www-form-urlencoded")):"attendance"===Uo?('
              'e.headers.Authorization="$unrelatedHeader")',
              200,
            );
          case '/berserker-auth/oauth/token':
            tokenRequests++;
            expect(request.headers['authorization'], accessHeader);
            expect(request.data, containsPair('username', 'ST-fixture+1'));
            return ResponseBody.fromString(
              '{"access_token":"ticket-$tokenRequests"}',
              200,
            );
          case '/charge/feeitem/getThirdData':
            chargeRequests++;
            expect(request.headers['authorization'], chargeHeader);
            expect(
              request.headers['synjones-auth'],
              'bearer ticket-$chargeRequests',
            );
            return ResponseBody.fromString(
              chargeRequests == 1
                  ? '{"code":"400"}'
                  : '{"code":0,"map":{"data":[{"name":"16栋A区","value":"471&16栋A区"}]}}',
              200,
            );
        }
        throw StateError('unexpected fixture endpoint: ${request.uri}');
      });
      final card = CampusCardApi(
        CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      expect(await card.buildings(CampusCardSite.yuntang), [
        (id: '471&16栋A区', label: '16栋A区'),
      ]);
      expect(tokenRequests, 2);
      expect(chargeRequests, 2);
    },
  );

  test(
    'campus card treats 500 missing-user reply as an expired token once',
    () async {
      final accessHeader =
          'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
      final chargeHeader =
          'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
      var chargeRequests = 0;
      final adapter = _RoutingAdapter((request) {
        if (request.uri.host == CampusHttp.vpnHost &&
            request.uri.path ==
                '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu') {
          return _reply(
            302,
            location: '${CampusVpnSite.card.root}/plat/?ticket=ST-fixture',
          );
        }
        if (request.uri.host == CampusHttp.vpnHost &&
            request.uri.path == '${CampusVpnSite.card.root}/plat/') {
          return _reply(200);
        }
        switch (request.uri.path) {
          case '/plat/':
            return ResponseBody.fromString(
              '<script src="/plat/js/app.a123.js"></script>',
              200,
            );
          case '/plat/js/app.a123.js':
            return ResponseBody.fromString(
              '"/berserker-auth/oauth/token" Authorization:"$accessHeader"',
              200,
            );
          case '/charge-app/':
            return ResponseBody.fromString(
              '<script src="./static/js/app.99ff.js"></script>',
              200,
            );
          case '/charge-app/static/js/app.99ff.js':
            return ResponseBody.fromString(
              '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
              '"getThirdData"!==t[t.length-1])',
              200,
            );
          case '/berserker-auth/oauth/token':
            return ResponseBody.fromString('{"access_token":"fresh-tok"}', 200);
          case '/charge/feeitem/getThirdData':
            chargeRequests++;
            return ResponseBody.fromString(
              chargeRequests == 1
                  ? '{"msg":"未获取到用户信息","code":500}'
                  : '{"code":200,"map":{"data":[{"name":"A201","value":"40010&A201"}]}}',
              200,
            );
        }
        throw StateError('unexpected fixture endpoint: ${request.uri}');
      });
      final card = CampusCardApi(
        CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      expect(await card.rooms(CampusCardSite.yuntang, '471&16栋A区'), [
        (id: '40010&A201', label: 'A201'),
      ]);
      expect(chargeRequests, 2);
    },
  );

  test('only a clear gateway expiry can drop the session', () async {
    for (final (status, body, expected) in [
      (500, '<html>gateway</html>', CampusGatewayStatus.uncertain),
      (200, '{"code":401}', CampusGatewayStatus.expired),
      (200, '{"code":"3010","message":"会话已过期"}', CampusGatewayStatus.expired),
      (
        200,
        '{"code":"200","data":{"name":"fixture"}}',
        CampusGatewayStatus.active,
      ),
      (200, '{"code":0,"data":{"name":"fixture"}}', CampusGatewayStatus.active),
    ]) {
      final adapter = _FixtureAdapter([ResponseBody.fromString(body, status)]);
      final result = await CampusGateway(
        CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      ).probe();
      expect(result, expected);
    }
  });

  test(
    'gateway probe treats redirect to proxied CAS login as expired and physics reconnects once',
    () async {
      var renewed = false;
      var reconnectCount = 0;
      final adapter = _RoutingAdapter((request) {
        if (request.uri.path == '/enclient/api/users/info') {
          if (!renewed) {
            return _reply(
              302,
              location: CampusVpnSite.auth.uri('/authserver/login').toString(),
            );
          }
          return ResponseBody.fromString('{"code":0}', 200);
        }
        if (request.uri.path == '${CampusVpnSite.auth.root}/authserver/login') {
          return ResponseBody.fromString('<html>cas login</html>', 200);
        }
        final body = switch (request.uri.pathSegments.last) {
          'Index.aspx' => '<html>实验主页</html>',
          'login.aspx' => 'true|',
          'myalltasklist.aspx' =>
            '<table id="gvList"><tr><th>编号</th></tr><tr><td>1</td><td>续期实验</td>'
                '<td>1</td><td>老师</td><td>地点</td>'
                '<td>2026-10-14 15:45 -  18:00</td><td>2</td><td>7周</td></tr></table>',
          'GeneralCourseScore.aspx' =>
            '<table id="gvList"><tr><th>编号</th></tr><tr><td>暂无记录</td></tr></table>',
          'choosecourse.aspx' =>
            '<table class="grid"><tr><th>项目编号</th><th>项目名称</th></tr></table>'
                '<table class="grid"><tr><td>暂无记录</td></tr></table>',
          _ => throw StateError('unexpected request: ${request.uri}'),
        };
        return ResponseBody.fromString(body, 200);
      });
      final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
      expect(await CampusGateway(client).probe(), CampusGatewayStatus.expired);
      final api = CampusPhysicsApi(client);
      final dataset = await api.read(
        const CampusCredentials(studentId: 'fixture01', password: 'fixture'),
        reconnectGateway: () async {
          reconnectCount++;
          renewed = true;
        },
      );
      expect(reconnectCount, 1);
      expect(dataset.entries.single.title, '续期实验');
    },
  );

  test(
    'physics reads all schedule pages and refuses a malformed second page',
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
            'login.aspx' => 'true|',
            'myalltasklist.aspx' when request.method == 'POST' =>
              failure ? '<html>异常页</html>' : table(experiment('2', '第二页实验')),
            'myalltasklist.aspx' =>
              '<input type="hidden" name="__VIEWSTATE" value="fixture-view">'
                  '${table(experiment('1', '第一页实验'))}'
                  '''<div id="pager1"><a href="javascript:__doPostBack('pager1','2')">2</a></div>''',
            'choosecourse.aspx' =>
              '<p>应选：2 已选：1</p>'
                  '<table class="grid"><tr><th>项目编号</th><th>项目名称</th></tr></table>'
                  '<table class="grid"><tr><td>暂无记录</td></tr></table>',
            'GeneralCourseScore.aspx' => table('<tr><td>暂无记录</td></tr>'),
            _ => throw StateError('unexpected fixture endpoint'),
          };
          return ResponseBody.fromString(body, 200);
        });
        final api = CampusPhysicsApi(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        final read = api.read(
          const CampusCredentials(studentId: 'fixture01', password: 'fixture'),
          reconnectGateway: () async => fail('unexpected gateway renew'),
        );
        if (failure) {
          await expectLater(read, throwsA(isA<CampusRequestException>()));
        } else {
          expect((await read).entries.map((e) => e.title), ['第一页实验', '第二页实验']);
        }
        final posted = adapter.seen.singleWhere(
          (r) =>
              r.method == 'POST' && r.uri.path.endsWith('myalltasklist.aspx'),
        );
        expect(posted.data, containsPair('__VIEWSTATE', 'fixture-view'));
        expect(posted.data, containsPair('__EVENTTARGET', 'pager1'));
        expect(posted.data, containsPair('__EVENTARGUMENT', '2'));
      }
    },
  );

  test(
    'physics accepts single-page AspNetPager text, rejects multi-page linkless pager, and maps wrong password',
    () async {
      String table(String values) =>
          '<table id="gvList"><tr><th>编号</th></tr>$values</table>';
      const row =
          '<tr><td>1</td><td>单页实验</td><td>1</td><td>老师</td><td>地点</td>'
          '<td>2026-10-14 15:45 -  18:00</td><td>2</td><td>7周</td></tr>';
      for (final (pagerHtml, shouldFail) in [
        ('每页20条记录,共1页,当前第1页,共10条记录 首页上一页1下一页尾页转到页', false),
        ('每页20条记录,共2页,当前第1页,共25条记录 首页上一页1下一页尾页转到页', true),
        (
          '''每页20条记录,共2页,当前第1页,共25条记录 <a href="javascript:__doPostBack('pager1','1')">1</a>''',
          true,
        ),
      ]) {
        final adapter = _RoutingAdapter((request) {
          final body = switch (request.uri.pathSegments.last) {
            'info' => '{"code":0}',
            'Index.aspx' => '<html>实验主页</html>',
            'login.aspx' => 'true|',
            'myalltasklist.aspx' =>
              '${table(row)}<div id="pager1">$pagerHtml</div>',
            'GeneralCourseScore.aspx' =>
              '${table('<tr><td>暂无记录</td></tr>')}<div id="pager1">每页15条记录,共1页,当前第1页,共0条记录</div>',
            'choosecourse.aspx' =>
              '<table class="grid"><tr><th>项目编号</th><th>项目名称</th></tr></table>'
                  '<table class="grid"><tr><td>暂无记录</td></tr></table>',
            _ => throw StateError('unexpected fixture endpoint'),
          };
          return ResponseBody.fromString(body, 200);
        });
        final api = CampusPhysicsApi(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        final future = api.read(
          const CampusCredentials(studentId: 'fixture01', password: 'fixture'),
          reconnectGateway: () async => fail('unexpected gateway renew'),
        );
        if (shouldFail) {
          await expectLater(future, throwsA(isA<CampusRequestException>()));
        } else {
          expect((await future).entries.single.title, '单页实验');
        }
      }

      final badPwdAdapter = _RoutingAdapter((request) {
        final body = switch (request.uri.pathSegments.last) {
          'info' => '{"code":0}',
          'Index.aspx' => '<html>实验主页</html>',
          'login.aspx' => '用户名或者密码错误!',
          _ => throw StateError('unexpected fixture endpoint'),
        };
        return ResponseBody.fromString(body, 200);
      });
      final badPwdApi = CampusPhysicsApi(
        CampusHttp(dio: Dio()..httpClientAdapter = badPwdAdapter),
      );
      await expectLater(
        badPwdApi.read(
          const CampusCredentials(studentId: 'fixture01', password: 'wrong'),
          reconnectGateway: () async => fail('unexpected gateway renew'),
        ),
        throwsA(
          isA<CampusAuthException>().having(
            (e) => e.issue,
            'issue',
            CampusAuthIssue.platformPassword,
          ),
        ),
      );
    },
  );
  test(
    'relative redirects collect every cookie and a validated gateway fragment',
    () async {
      final adapter = _FixtureAdapter([
        _reply(
          302,
          location: 'login/confirm',
          cookies: ['a=one; Path=/', 'b=two; Path=/'],
        ),
        _reply(
          303,
          location: 'https://vpn.csust.edu.cn/enclient/#accessToken=example',
        ),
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
    },
  );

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
        await expectLater(
          client.request(uri, form: {'password': 'fixture'}),
          throwsA(isA<CampusRequestException>()),
        );
        expect(adapter.seen, hasLength(1));
      }
    },
  );

  test(
    'FB-020 CampusAuth strips WebVPN rurl/gate redirect cookies before CAS sign-in and forgetVpnSession preserves CASTGC',
    () async {
      final proxyCas = CampusVpnSite.auth.uri('/authserver/login', {
        'service':
            'https://vpn.csust.edu.cn:443/enclient/api/users/auth/cas/callback',
      });
      final cardLogin = CampusVpnSite.card.uri(
        '/berserker-auth/cas/login/wisedu',
      );
      const castgc = 'CASTGC';
      const savedTicket = '$castgc=fixture-kept';
      var cardProbes = 0;
      final adapter = _RoutingAdapter((request) {
        final cookie = (request.headers['cookie'] as String?) ?? '';
        if (request.uri.path == cardLogin.path) {
          return _reply(
            302,
            location: 'https://vpn.csust.edu.cn/enclient/',
            cookies: [
              'GUESTSESSIONID=dirty-guest; Path=/',
              'rurl=${Uri.encodeComponent(cardLogin.toString())}; Path=/',
              'gate=https://vpn.csust.edu.cn; Path=/',
              if (cardProbes++ == 0) '$savedTicket; Path=/',
            ],
          );
        }
        if (request.uri.path == '/enclient/') {
          return ResponseBody.fromString('<html>enclient</html>', 200);
        }
        if (request.uri.path ==
            '/enclient/api/users/admin/custom/page/login/sso/cas') {
          return _reply(302, location: proxyCas.toString());
        }
        if (request.uri.path == '${CampusVpnSite.auth.root}/authserver/login' &&
            request.method == 'GET') {
          return ResponseBody.fromString(
            '<form id="pwdFromId"><input name="execution" value="exec-1">'
            '<input id="pwdEncryptSalt" value="0123456789abcdef"></form>',
            200,
            headers: {
              'set-cookie': ['GUESTSESSIONID=clean-cas; Path=/'],
            },
          );
        }
        if (request.uri.path ==
            '${CampusVpnSite.auth.root}/authserver/checkNeedCaptcha.htl') {
          return ResponseBody.fromString('{"isNeed":false}', 200);
        }
        if (request.uri.path == '${CampusVpnSite.auth.root}/authserver/login' &&
            request.method == 'POST') {
          // Real CSUST WebVPN redirects back to `rurl` instead of `/enclient/#accessToken=...`
          // whenever a stale `rurl` cookie is present on the gateway host.
          if (cookie.contains('rurl=') || cookie.contains('gate=')) {
            return _reply(302, location: cardLogin.toString());
          }
          return _reply(
            302,
            location:
                'https://vpn.csust.edu.cn/enclient/#/login/wxLoginLoading?accessToken=fresh-gw',
          );
        }
        if (request.uri.path == '/enclient/api/users/info') {
          return ResponseBody.fromString(
            cookie.contains('access_token=fresh-gw')
                ? '{"code":0}'
                : '{"code":"3010"}',
            200,
          );
        }
        throw StateError('unexpected request: ${request.uri}');
      });
      final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
      // Pollute cookie jar via unauthenticated card SSO probe.
      await client.request(cardLogin);
      client.forgetVpnSession();
      final auth = CampusAuth(client);
      final challenge = await auth.begin('synthetic');
      expect(challenge, isNotNull);
      final begin = adapter.seen.singleWhere(
        (request) =>
            request.uri.path ==
            '/enclient/api/users/admin/custom/page/login/sso/cas',
      );
      expect(begin.headers['cookie'], contains(savedTicket));
      expect(begin.headers['cookie'], isNot(contains('GUESTSESSIONID=')));
      // Simulate a concurrent unauthenticated probe injecting rurl/gate between begin() and signIn().
      await client.request(cardLogin);
      await auth.signIn(challenge!, 'fixture-pwd', '');
      final casPost = adapter.seen.singleWhere(
        (r) =>
            r.method == 'POST' &&
            r.uri.path == '${CampusVpnSite.auth.root}/authserver/login',
      );
      final postCookie = (casPost.headers['cookie'] as String?) ?? '';
      expect(postCookie, isNot(contains('rurl=')));
      expect(postCookie, isNot(contains('gate=')));
      expect(postCookie, contains(savedTicket));
    },
  );

  test(
    'FB-020 permits 16 redirects only when the request starts at the card WebVPN login GET',
    () async {
      final cardLogin = CampusVpnSite.card.uri(
        '/berserker-auth/cas/login/wisedu',
      );
      final platCallback = CampusVpnSite.card.uri('/plat/', {
        'name': 'loginTransit',
        'ticket': 'ST-16hop',
      });
      final chainReplies = <ResponseBody>[
        for (var i = 0; i < 15; i++)
          _reply(302, location: cardLogin.toString()),
        _reply(302, location: platCallback.toString()),
        ResponseBody.fromString('<html>plat</html>', 200),
      ];
      final okClient = CampusHttp(
        dio: Dio()..httpClientAdapter = _FixtureAdapter(chainReplies),
      );
      final page = await okClient.request(cardLogin);
      expect(page.status, 200);
      expect(page.uri.queryParameters['ticket'], 'ST-16hop');

      for (final (start, form, requests) in [
        (cardLogin, null, 17),
        (cardLogin, {'fixture': 'form'}, 16),
        (CampusVpnSite.education.uri('/sso.jsp'), null, 16),
        (Uri.https(CampusHttp.cardHost, cardLogin.path), null, 16),
      ]) {
        final loopAdapter = _RoutingAdapter(
          (_) => _reply(302, location: cardLogin.toString()),
        );
        final loopClient = CampusHttp(
          dio: Dio()..httpClientAdapter = loopAdapter,
        );
        await expectLater(
          loopClient.request(start, form: form),
          throwsA(
            isA<CampusRequestException>().having(
              (e) => e.code,
              'code',
              CampusRequestFailure.redirect,
            ),
          ),
        );
        expect(loopAdapter.seen, hasLength(requests));
      }
    },
  );

  test('FB-020 renewal preserves a confirmed active gateway session', () async {
    final adapter = _RoutingAdapter((request) {
      expect(request.uri.path, '/enclient/api/users/info');
      expect(
        request.headers['cookie'],
        contains('access_token=active-fixture'),
      );
      return ResponseBody.fromString('{"code":0}', 200);
    });
    final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
    client.acceptGatewaySession(
      CampusHttpPage(
        Uri.https(CampusHttp.vpnHost, '/enclient/'),
        200,
        Uint8List(0),
        gatewayAccessToken: 'active-fixture',
      ),
    );
    await CampusAuth(client).renew('synthetic', 'fixture-pwd');
    await CampusAuth(client).renew('synthetic', 'fixture-pwd');
    expect(adapter.seen, hasLength(2));
    expect(adapter.seen.every((request) => request.method == 'GET'), isTrue);
  });

  test(
    'FB-020 renewal surfaces a captcha challenge without submitting it',
    () async {
      final casLogin = CampusVpnSite.auth.uri('/authserver/login');
      final adapter = _RoutingAdapter((request) {
        expect(request.method, 'GET');
        return switch (request.uri.pathSegments.last) {
          'cas' => _reply(302, location: casLogin.toString()),
          'login' => ResponseBody.fromString(
            '<form id="pwdFromId"><input name="execution" value="fixture">'
            '<input id="pwdEncryptSalt" value="0123456789abcdef"></form>',
            200,
          ),
          'checkNeedCaptcha.htl' => ResponseBody.fromString(
            '{"isNeed":true}',
            200,
          ),
          'getCaptcha.htl' => ResponseBody.fromString('fixture-image', 200),
          _ => throw StateError('unexpected captcha fixture endpoint'),
        };
      });
      final client = CampusHttp(dio: Dio()..httpClientAdapter = adapter);
      await expectLater(
        CampusAuth(client).renew('synthetic', 'fixture-pwd'),
        throwsA(
          isA<CampusAuthException>().having(
            (error) => error.issue,
            'issue',
            CampusAuthIssue.captcha,
          ),
        ),
      );
      expect(adapter.seen, hasLength(4));
    },
  );
}
