import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_http.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_auth.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_physics_api.dart';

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
                '${table(experiment('1', '第一页实验') + r"""<tr><td><a href="javascript:__doPostBack('gvList','Page$2')">2</a></td></tr>""")}',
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
        await expectLater(read, throwsA(anything));
      } else {
        expect((await read).entries.map((e) => e.title), ['第一页实验', '第二页实验']);
      }
      final posted = adapter.seen.singleWhere((r) =>
          r.method == 'POST' && r.uri.path.endsWith('myalltasklist.aspx'));
      expect(posted.data, containsPair('__VIEWSTATE', 'fixture-view'));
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
