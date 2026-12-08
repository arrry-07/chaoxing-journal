import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';

class ClassroomFixture {
  bool formalFails = false,
      listFails = false,
      taskFails = false,
      wrongUser = false;
  bool submittedTask = false, deleted = false, sendPersonalUid = true;
  bool includeQuiz = true;
  bool? answered = false;
  bool invalidExtraCourse = false, hasFormal = false, duplicateActivity = false;
  int totalCourses = 1, taskHttpStatus = 200;
  String activeClass = '11';
  final paths = <String>[];
  Completer<void>? gate;
  final started = Completer<void>();
  late final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          paths.add(o.uri.path);
          dynamic data;
          var code = 200;
          switch (o.uri.path) {
            case '/mycourse/backclazzdata':
              data = {
                'courses': [
                  for (var i = 0; i < totalCourses; i++)
                    {
                      'courseId': '${7 + i}',
                      'clazzId': '${11 + i}',
                      'courseName': '合成课程',
                      'cpi': '8',
                    },
                  if (invalidExtraCourse)
                    {'courseId': 'invalid-course', 'clazzId': 'invalid-class'},
                ],
              };
            case '/visit/stucoursemiddle':
              if (formalFails) {
                code = 403;
                data = 'forbidden';
              } else {
                data = '<input id="workEnc" value="synthetic">';
              }
            case '/mooc2/work/list':
              final q = o.uri.queryParameters;
              final url = Uri.encodeComponent(
                'https://mooc1.chaoxing.com/work/task?courseId=${q['courseId']}&classId=${q['classId']}&workId=9&enc=synthetic',
              );
              data = hasFormal
                  ? '<li onclick="goTask(this);" data="$url"><p class="overHidden2 fl">合成正式作业</p><p class="status fl">已提交</p></li>'
                  : '<div class="no_data">暂无作业</div>';
            case '/work/task':
              data = '作答时间：2026-01-01 00:00 至 2026-01-01 00:30';
            case '/v2/apis/active/student/activelist':
              activeClass = o.queryParameters['classId'].toString();
              expect(o.queryParameters['showNotStartedActive'], 0);
              data = listFails
                  ? {'result': 0}
                  : {
                      'result': 1,
                      'data': {
                        'activeList': [
                          {'id': '35', 'activeType': 35, 'nameOne': '个人任务'},
                          if (includeQuiz)
                            {
                              'id': duplicateActivity ? '35' : '42',
                              'activeType': 42,
                              'nameOne': '随堂练习',
                            },
                          {'id': '47', 'activeType': 47, 'nameOne': '计时器'},
                        ],
                      },
                    };
            case '/v2/apis/taskStu/getActiveInfoForMe':
              if (gate != null) {
                if (!started.isCompleted) started.complete();
                await gate!.future;
              }
              data = {
                'result': 1,
                'data': {
                  'isNorm': 1,
                  'toAnswerPage': 1,
                  'useNoteEditor': 1,
                  'isDelete': deleted ? 1 : 0,
                },
              };
            case '/v2/apis/task/getTaskActiveInfo':
              data = {'result': 1, 'data': active('35')};
            case '/v2/apis/taskStu/getMyGroupInfo':
              if (taskFails || taskHttpStatus != 200) {
                code = taskFails ? 403 : taskHttpStatus;
                data = 'forbidden';
              } else {
                data = {
                  'result': 1,
                  'data': {
                    'pptUserAttend': attend('35'),
                    'groupId': 9,
                    'taskGroupInfo': {
                      'activeId': '35',
                      'id': 9,
                      'submitStatus': submittedTask ? 1 : 0,
                      'submitTime': submittedTask ? 1796140000000 : null,
                    },
                  },
                };
              }
            case '/v2/apis/quiz/quizDetail2':
              expect(o.queryParameters['moreClassAttendEnc'], '');
              expect(o.queryParameters['DB_STRATEGY'], 'PRIMARY_KEY');
              expect(o.queryParameters['STRATEGY_PARA'], 'activeId');
              data = {
                'result': 1,
                'data': {
                  'pptActive': active('42'),
                  'hasAnswerPermission': 1,
                  'pptUserAttend': attend('42'),
                },
              };
            case '/v2/apis/studentQuestion/getAnswerResult':
              data = {
                'result': 1,
                'data': {
                  'uid': wrongUser ? 'other' : '123',
                  'isAnswered': answered,
                  'active': active('42'),
                },
              };
            default:
              throw StateError('unexpected synthetic request');
          }
          h.resolve(
            Response(
              requestOptions: o,
              statusCode: code,
              data: data,
              headers: Headers.fromMap({
                if (sendPersonalUid)
                  'set-cookie': [
                    'UID=123; Domain=.chaoxing.com; Path=/; Secure',
                  ],
              }),
            ),
          );
        },
      ),
    );
  Map<String, dynamic> active(String id) => {
    'id': id,
    'clazzid': activeClass,
    'courseId': null,
    'activeType': int.parse(id),
    'endtime': id == '35' ? 1893456000000 : 1796140800000,
    'status': 2,
  };
  Map<String, dynamic> attend(String id) => {
    'uid': '123',
    'activeId': id,
    'groupId': 9,
    'status': 0,
  };
}

const publication = '11111111-1111-4111-8111-111111111111';
const relation = '22222222-2222-4222-8222-222222222222';
const studentPath = '/ai-evaluate/v2/redirect/active/stu';
const answerPath = '/mooc2-ans/ai-evaluate/v2/answer';
const studentUrl =
    'https://mooc2-ans.chaoxing.com$studentPath?courseid=7&clazzid=11&publishUuid=$publication';

class AiFixture {
  bool mixed = false;
  final extraActivities = <Map<String, Object>>[];
  int personalHttp = 200;
  final legacy = ClassroomFixture();
  bool completed = false, wrongUser = false, failPersonal = false;
  bool verifyClassroomDetail = false;
  bool wrongPerson = false, wrongRelation = false, missingEntry = false;
  final paths = <String>[];
  Completer<void>? gate;
  final started = Completer<void>();
  late final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          paths.add(o.uri.path);
          dynamic body;
          var status = 200;
          final headers = <String, List<String>>{
            'set-cookie': ['UID=123; Domain=.chaoxing.com; Path=/; Secure'],
          };
          switch (o.uri.path) {
            case '/mycourse/backclazzdata':
              body = {
                'courses': [
                  {
                    'courseId': '7',
                    'clazzId': '11',
                    'courseName': '合成课程',
                    'cpi': '8',
                  },
                ],
              };
            case '/visit/stucoursemiddle':
              body = '<input id="workEnc" value="synthetic">';
            case '/mooc2/work/list':
              body = mixed
                  ? '<li onclick="goTask(this);" data="https%3A%2F%2Fmooc1.chaoxing.com%2Fwork%2Ftask%3FcourseId%3D7%26classId%3D11%26workId%3D9"><p class="overHidden2 fl">合成正式作业</p><p class="status fl">已提交</p></li>'
                  : '<div class="no_data">暂无作业</div>';
            case '/v2/apis/active/student/activelist':
              body = {
                'result': 1,
                'data': {
                  'activeList': [
                    ...extraActivities,
                    if (mixed) ...[
                      {'id': '35', 'activeType': 35, 'nameOne': '个人任务'},
                      {'id': '42', 'activeType': 42, 'nameOne': '随堂练习'},
                    ],
                    {
                      'id': '77',
                      'activeType': 77,
                      'nameOne': 'AI 实践',
                      'status': 2,
                      'userStatus': 1,
                      'isLook': 1,
                      if (!missingEntry)
                        'content': jsonEncode({'stuUrl': studentUrl}),
                    },
                  ],
                },
              };
            case studentPath:
              status = 302;
              body = '';
              headers['location'] = [
                'https://mooc2-ans.chaoxing.com$answerPath?courseid=7&clazzid=11&cpi=8&publishRelationUuid=$relation',
              ];
            case answerPath:
              body = [
                '<input id="courseId" value="7">',
                '<input id="clazzId" value="11">',
                '<input id="cpi" value="8">',
                '<input id="currentUserId" value="${wrongUser ? 'other' : '123'}">',
                '<input id="publishRelationUuid" value="$relation">',
              ].join();
            case '$answerPath/load-data':
              if (gate != null) {
                if (!started.isCompleted) started.complete();
                await gate!.future;
              }
              status = personalHttp;
              expect(o.queryParameters['publishRelationUuid'], relation);
              expect(o.queryParameters['cpi'], '8');
              expect(o.queryParameters['recordUuid'], '');
              body = {
                'status': !failPersonal,
                'data': {
                  'personId': wrongPerson ? '999' : '8',
                  'publishRelationUuid': wrongRelation ? publication : relation,
                  'answerCount': completed ? 2 : 0,
                  'scoreCount': completed ? 2 : 0,
                  if (completed) 'answerScore': 88,
                  'publishSetting': {'scoreType': 2, 'reachStandard': 60},
                  'endTime': '2030-01-02 00:00:00',
                  'answerRecords': <dynamic>[],
                },
              };
            default:
              if (verifyClassroomDetail &&
                  o.uri.path == '/v2/apis/taskStu/getActiveInfoForMe') {
                status = 202;
                body = {'status': false, 'code': 9010};
                break;
              }
              if (mixed) {
                h.resolve(await legacy.dio.fetch(o));
                return;
              }
              throw StateError('unexpected synthetic AI request ${o.uri.path}');
          }
          h.resolve(
            Response(
              requestOptions: o,
              statusCode: status,
              data: body,
              headers: Headers.fromMap(headers),
            ),
          );
        },
      ),
    );
}

const course = ChaoxingCourseRef(
  courseId: '7',
  clazzId: '11',
  courseName: '合成课程',
);
const phoneEmpty =
    '<div class="ybox"><p class="blankTips">您好，本课程下暂未收到考试</p></div>';
String phoneRow(
  String state, {
  String id = '99',
  String courseId = '7',
  bool more = false,
}) =>
    '<table class="listTable"><tr data="/exam/phone/task-exam?courseId=$courseId&amp;classId=11&amp;taskrefId=$id"><td>合成考试</td><td>不得保留成绩</td><td>$state</td><td></td></tr></table><script>var havemore=$more;</script>';
String pcRow({
  String end = '2030-04-02 10:00',
  String start = '2030-04-01 09:00',
  String courseId = '7',
  String examId = '99',
  int total = 1,
}) =>
    '''<input id="courseId" value="$courseId"><input id="classId" value="11"><ul><li class="lookLi"><div class="titTxt"><p><a title="合成考试" onclick="show(0)">合成考试</a></p><span>$start 至 $end</span><span><strong>已完成<strong onclick="goTest('$courseId','$examId','2','2030','3','0','secret')">不得保留成绩</strong></strong></span></div></li></ul><script>page.showPage(0/9+1,Math.ceil($total/9),"changePage");</script>''';
String notViewablePcRow() =>
    '''<input id="courseId" value="7"><input id="classId" value="11"><ul><li class="lookLi"><div class="titTxt"><p><a title="合成考试" onclick="WAY.box.show({'divid':'notAllowLookPaperWin'});">合成考试</a></p><span>2030-04-01 09:00 至 2030-04-02 10:00</span><span><strong>已完成</strong></span></div><div class="titOper"><span>查看</span></div></li></ul><script>page.showPage(0/9+1,Math.ceil(1/9),"changePage");</script>''';
const accountEmpty =
    '<table class="dataTable"><tr><th>考试名称</th><th>作答状态</th></tr></table><script>page.showPage(0/12+1,Math.ceil(0/12));</script>';

String accountGoRow({
  required String title,
  required String time,
  String courseId = '7',
  String clazzId = '11',
  String examId = '99',
  String personal = '未交',
}) {
  final refer = Uri.encodeComponent(
    '/exam-ans/exam/test/examcode/examnotes?courseId=$courseId&classId=$clazzId&examId=$examId',
  );
  return '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  <tr class="dataTr">
    <td>1</td><td>$title</td><td>$time</td><td>100</td><td>已过期</td><td>$personal</td><td>--</td><td>线上</td>
    <td><a href="javascript:;" onclick="go('https://mooc1-api.chaoxing.com/exam-ans/mycourse/transfer?moocId=$courseId&amp;clazzid=$clazzId&amp;refer=$refer', stopExam)">查看</a></td>
  </tr>
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
}

class ExamFixture {
  Dio? legacy;
  bool emptyPhone = false;
  bool redirectedMiddle = false, compoundNotice = false;
  String? unsignedCoursePage;
  bool vueExamRedirect = false;
  int middleReads = 0;
  String redirectedClass = '11';
  String redirectedExtras = '';
  String pcMetadata = '';
  List<Map<String, dynamic>>? noticeRows;
  int examHttp = 200;
  int courseCount = 1;
  bool phoneTimeout = false, pcTimeout = false, phoneSecondPageFails = false;
  String? examRetryAfter, verificationPath;
  bool phoneSecondPageMalformed = false;
  int formalHttp = 200;
  bool partialPc = false;
  bool notViewablePc = false;
  int extraPhoneExams = 0;
  bool badPc = false, repeatPhone = false, unsafeRedirect = false;
  String phoneState = '完成';
  String accountHtml = accountEmpty;
  int accountHttp = 200, noticeHttp = 200;
  Completer<void>? gate;
  final started = Completer<void>();
  final requests = <RequestOptions>[];
  late final Dio dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          requests.add(o);
          dynamic body = '';
          var status = 200;
          final headers = <String, List<String>>{};
          if (o.uri.path == verificationPath) {
            h.resolve(
              Response(
                requestOptions: o,
                statusCode: 200,
                data: '<html><p>请完成安全验证</p></html>',
              ),
            );
            return;
          }
          switch (o.uri.path) {
            case '/mycourse/backclazzdata':
              if (legacy != null) {
                h.resolve(await legacy!.fetch<dynamic>(o));
                return;
              }
              body = {
                'courses': [
                  for (var i = 7; i < 7 + courseCount; i++)
                    {'courseId': '$i', 'clazzId': '11', 'courseName': '合成课程'},
                ],
              };
            case '/visit/stucoursemiddle':
              body =
                  '<input id="workEnc" value="synthetic"><input id="examEnc" value="synthetic">';
              middleReads++;
              if (unsignedCoursePage != null) body = unsignedCoursePage;
              // Force the exam reader to revisit the entry in redirect scenarios;
              // a complete first credential page is legitimately shared in-sync.
              if (redirectedMiddle && middleReads == 1) {
                body = '<input id="workEnc" value="synthetic">';
              }
              if (redirectedMiddle && middleReads > 1) {
                status = 302;
                headers['location'] = [
                  'https://mooc2-ans.chaoxing.com${vueExamRedirect ? '/mooc2-ans-vue/fanyav3/stu' : '/mooc2-ans/mycourse/stu'}?courseid=7&clazzid=$redirectedClass$redirectedExtras',
                ];
              }
            case '/mooc2-ans/mycourse/stu':
              body =
                  '<input id="workEnc" value="synthetic"><input id="examEnc" value="synthetic">';
            case '/mooc2-ans-vue/fanyav3/stu':
              body = '<main>新版课程</main>';
            case '/mooc-ans/work/api/task':
              if (unsignedCoursePage != null) {
                body = {'status': true, 'total': 0, 'data': []};
              }
            case '/mooc2/work/list':
              if (legacy != null) {
                h.resolve(await legacy!.fetch<dynamic>(o));
                return;
              }
              body = '<div>暂无作业</div>';
              status = formalHttp;
            case '/phone/moocAnalysis/examList':
            case '/mooc-ans/phone/moocAnalysis/examList':
              if (gate != null) {
                if (!started.isCompleted) started.complete();
                await gate!.future;
              }
              if (phoneTimeout) {
                h.reject(
                  DioException(
                    requestOptions: o,
                    type: DioExceptionType.connectionTimeout,
                  ),
                );
                return;
              }
              if (examRetryAfter != null) {
                headers['retry-after'] = [examRetryAfter!];
              }
              status = phoneSecondPageFails && o.method == 'POST'
                  ? 500
                  : examHttp;
              final courseId = o.uri.queryParameters['courseId'] ?? '7';
              body = emptyPhone
                  ? phoneEmpty
                  : [
                      phoneRow(
                        phoneState,
                        courseId: courseId,
                        more:
                            repeatPhone ||
                            phoneSecondPageFails ||
                            phoneSecondPageMalformed,
                      ),
                      for (var i = 0; i < extraPhoneExams; i++)
                        phoneRow('未开始', id: '${100 + i}'),
                    ].join();
              if (phoneSecondPageMalformed && o.method == 'POST') {
                body = '<html>无法识别的列表</html>';
              }
              if (unsafeRedirect) {
                status = 302;
                headers['location'] = [
                  'https://mooc1.chaoxing.com/exam/test/testStart',
                ];
              }
            case '/exam/test':
              if (pcTimeout) {
                h.reject(
                  DioException(
                    requestOptions: o,
                    type: DioExceptionType.connectionTimeout,
                  ),
                );
                return;
              }
              body = badPc
                  ? '<unknown>'
                  : notViewablePc
                  ? notViewablePcRow()
                  : pcRow(courseId: o.uri.queryParameters['courseId']!) +
                        pcMetadata;
              if (partialPc) {
                if (o.uri.queryParameters['start'] == '0') {
                  body = [
                    for (var i = 0; i < 9; i++)
                      pcRow(total: 10).replaceAll("'99'", "'${100 + i}'"),
                  ].join();
                } else {
                  status = 403;
                  body = 'unavailable';
                }
              }
            case '/exam-ans/exam/test/examcode/examlist':
              body = accountHtml;
              status = accountHttp;
            case '/work/task':
              body = '作答时间：2026-01-01 00:00 至 2026-01-01 00:30';
            case '/pc/notice/getNoticeList':
              expect(o.method, 'POST');
              status = noticeHttp;
              body = (o.data as Map)['lastValue'] == ''
                  ? {
                      'status': true,
                      'notices': {
                        'lastGetId': 'cursor',
                        'list':
                            noticeRows ??
                            [
                              {
                                'uuid': compoundNotice
                                    ? 'synthetic-notice:opaque-resource'
                                    : 'notice-1',
                                'title': '考试安排通知',
                                'content': '请核对考试地点',
                                'sendTime': '2030-04-01',
                                'completeTime': '2030-04-02',
                              },
                              {
                                'uuid': 'notice-2',
                                'title': '普通通知',
                                'content': '欢迎',
                              },
                            ],
                      },
                    }
                  : {'status': true};
            default:
              if (legacy != null) {
                h.resolve(await legacy!.fetch<dynamic>(o));
                return;
              }
              throw StateError('unexpected route ${o.uri.path}');
          }
          h.resolve(
            Response(
              requestOptions: o,
              data: body,
              statusCode: status,
              headers: Headers.fromMap(headers),
            ),
          );
        },
      ),
    );
  ChaoxingLocalClient client() => ChaoxingLocalClient(
    dio: dio,
    enableClassroomTasks: false,
    wait: (_) async {},
  );
}
