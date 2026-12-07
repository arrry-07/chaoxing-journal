import 'dart:convert';

import 'package:test/test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';

void main() {
  const examNotice = {
    'uuid': 'exam-notice',
    'title': '考试通知',
    'content': '考试名称：计算机网络期末\n考试时间：2026-12-21 09:00 至 2026-12-21 11:00',
  };
  Map<String, Object> noticePage(Map<String, Object> courseNotice) => {
    'status': true,
    'notices': {
      'lastGetId': 'next',
      'list': [examNotice, courseNotice],
    },
  };

  test(
    'notice evidence records time shapes, relations and known wrapper keys',
    () {
      final evidence = SyncEvidenceAccumulator();
      final notice = {
        'uuid': 'anonymous-notice',
        'title': '示例课程名称',
        'content': '截止时间：2026-12-21 09:00',
        'sendTime': '2026-12-21 08:00',
        'completeTime': '2026-12-21 09:00',
        'attachment': [
          {
            'att_work': <String, Object?>{},
            'private_wrapper_key': 'private body',
          },
        ],
      };
      final page = ChaoxingNoticeParser.parsePage(
        noticePage(notice),
        now: DateTime.utc(2026, 12, 21),
        evidence: evidence,
      );
      expect(page?.rows, hasLength(2));
      final probes = evidence.snapshot.toJson();
      expect(probes['noticeTime'], {
        'total': 2,
        'send': {'dt': 1, 'miss': 1},
        'comp': {'dt': 1, 'miss': 1},
        'rel': {'afterSend': 1, 'eqBodyEvt': 1},
      });
      expect(probes['groupActivity'], {
        'attachKinds': {'att_work': 1},
      });
      expect(jsonEncode(probes), isNot(contains('示例课程名称')));
      expect(jsonEncode(probes), isNot(contains('2026-12-21')));
      expect(jsonEncode(probes), isNot(contains('private_wrapper_key')));
    },
  );

  test(
    'large raw notice page returns both projections and the exam cursor',
    () async {
      final raw = jsonEncode(
        noticePage({
          'uuid': 'course-notice',
          'title': '《计算机网络》课程安排',
          'content': 'padding' * 5000,
        }),
      );
      expect(raw.length, greaterThan(ChaoxingExamParser.isolateParseThreshold));
      final result = await ChaoxingExamParser.evaluateNoticeResponseAsync(
        data: raw,
        uri: Uri.https('notice.chaoxing.com', '/pc/notice/getNoticeList'),
        status: 200,
        location: '',
        retryAfterRaw: null,
        courses: const [
          ChaoxingCourseRef(courseId: '42', clazzId: '7', courseName: '计算机网络'),
        ],
      );
      expect(result.decision.issue, isNull);
      final parsed = result.page!;
      expect(parsed.rows.single.title, '计算机网络期末');
      expect(parsed.cursor, 'next');
      expect(parsed.courseRows, hasLength(2));
      final course = parsed.courseRows!.last;
      expect((course.courseId, course.clazzId), ('42', '7'));
      expect(course.summary, hasLength(4000));
    },
  );

  test(
    'challenge code invalidates an otherwise valid large notice page',
    () async {
      final raw = jsonEncode({
        ...noticePage({
          'uuid': 'course-notice',
          'title': '课程安排',
          'content': 'padding' * 5000,
        }),
        'code': '9010',
        'message': '请先登录',
      });
      final result = await ChaoxingExamParser.evaluateNoticeResponseAsync(
        data: raw,
        uri: Uri.https('notice.chaoxing.com', '/pc/notice/getNoticeList'),
        status: 202,
        location: '',
        retryAfterRaw: null,
        courses: const [],
      );
      expect(result.decision.issue?.kind, SyncIssueKind.verificationRequired);
      expect(result.page, isNull);
    },
  );

  test(
    'invalid non-exam notice only fails the course notice projection',
    () async {
      final raw = jsonEncode(noticePage({'title': '上课安排'}));
      final parsed = await ChaoxingExamParser.parseNoticePageBothAsync(
        raw,
        courses: const [],
      );
      expect(parsed!.rows.single.title, '计算机网络期末');
      expect(parsed.cursor, 'next');
      expect(parsed.courseRows, isNull);
      expect(
        await ChaoxingExamParser.parseNoticePageBothAsync('{broken'),
        isNull,
      );
    },
  );

  CourseNotice parseNotice(Map<String, dynamic> fields) =>
      ChaoxingNoticeParser.parsePage({
        'status': true,
        'notices': {
          'list': [
            {'uuid': 'synthetic-notice', 'title': '课程安排', ...fields},
          ],
        },
      })!.rows.single;

  test('completeTime alone does not supply publication metadata', () {
    final notice = parseNotice({'completeTime': '2030-05-02 14:30'});
    expect((notice.publishedAt, notice.publishedTrusted), (null, false));
  });

  test(
    'date-only sendTime keeps its date and precision with a completeTime',
    () {
      final notice = parseNotice({
        'sendTime': '2030-05-01',
        'completeTime': '2030-05-02 14:30',
      });
      expect(
        (notice.publishedAt?.toUtc(), notice.publishedTrusted),
        (DateTime.utc(2030, 4, 30, 16), false),
      );
    },
  );

  for (final (sendTime, expected) in <(Object, DateTime)>[
    (1903829400, DateTime.utc(2030, 5, 1, 1, 30)),
    ('1903829400000', DateTime.utc(2030, 5, 1, 1, 30)),
    ('2030-05-01 09：30：27', DateTime.utc(2030, 5, 1, 1, 30, 27)),
  ]) {
    test('precise sendTime $sendTime is the trusted publication instant', () {
      final notice = parseNotice({'sendTime': sendTime});
      expect(
        (notice.publishedAt?.toUtc(), notice.publishedTrusted),
        (expected, true),
      );
    });
  }

  for (final alias in ['classId', 'classid', 'jclassId', 'JcLaSsId']) {
    test('course notice resolves attachment identity from $alias', () {
      final notice = parseNotice({
        'attachment': [
          {
            'att_chat_course': {'CoUrSeId': 7, alias: ' 11 '},
          },
        ],
      });
      expect(notice.courseKey, '7:11');
    });
  }

  test(
    'course notice drops identity for conflicting attachment class aliases',
    () {
      final notice = parseNotice({
        'attachment': [
          {
            'att_web': {'courseId': 7, 'clazzId': 11, 'classId': 12},
          },
        ],
      });
      expect(notice.courseKey, isNull);
    },
  );

  test(
    'parses platformUnread strictly from string 0/1, sanitizes URLs, and respects 4-digit year times',
    () {
      final courses = const [
        ChaoxingCourseRef(courseId: '100', clazzId: '200', courseName: '高等数学'),
        ChaoxingCourseRef(courseId: '101', clazzId: '201', courseName: '大学物理'),
        ChaoxingCourseRef(courseId: '101', clazzId: '202', courseName: '大学物理'),
      ];

      final payload = {
        'status': true,
        'notices': {
          'lastGetId': 'cursor-1',
          'lastPage': false,
          'list': [
            {
              'uuid': 'notice-unique-1',
              'title': '《高等数学》第五次作业提醒',
              'content':
                  '<p>请前往 https://mooc1.chaoxing.com/work?enc=secretToken123 完成</p><p>截止时间：2030-05-10 23:59</p>',
              'rtf_content': '',
              'createrName': '张老师',
              'sendTime': '2030-05-01 09:30',
              'isread': '0',
            },
            {
              'uuid': 'notice-ambiguous-course',
              'title': '大学物理实验分组公告',
              'content':
                  '截止时间：05-10 23:59 点击 https://i.chaoxing.com/x?token=abc',
              'createrName': '物理教研室',
              'sendTime': '2030-05-01',
              'isread': '1',
            },
            {
              'uuid': 'notice-attached',
              'title': '实验报告说明',
              'content': '提交方式见通知',
              'createrName': '李老师',
              'sendTime': '2030-05-02 14:00',
              'isread': 0,
              'attachment': [
                {
                  'att_web': {
                    'courseId': '101',
                    'clazzId': '202',
                    'title': '大学物理',
                  },
                },
              ],
            },
          ],
        },
      };

      final parsed = ChaoxingNoticeParser.parsePage(payload, courses: courses);
      expect(parsed, isNotNull);
      expect(parsed!.cursor, 'cursor-1');
      expect(parsed.rows, hasLength(3));

      final first = parsed.rows[0];
      expect(first.platformUnread, isTrue);
      expect(first.localRead, isFalse);
      expect(first.courseKey, '100:200');
      expect(first.courseName, '高等数学');
      expect(first.summary, isNot(contains('secretToken123')));
      expect(first.summary, contains('（链接请在官方页面查看）'));
      expect(first.publishedTrusted, isTrue);
      expect(first.extractedEventTrusted, isTrue);
      expect(
        first.extractedEventAt!.toUtc(),
        DateTime.utc(2030, 5, 10, 15, 59),
      );

      final second = parsed.rows[1];
      expect(second.platformUnread, isFalse);
      expect(second.courseKey, isNull);
      expect(second.summary, isNot(contains('token=abc')));
      // Missing 4-digit year must not be guessed.
      expect(second.extractedEventAt, isNull);
      expect(second.extractedEventTrusted, isFalse);
      // Day-only date is parsed without claiming minute precision.
      expect(second.publishedAt, isNotNull);
      expect(second.publishedTrusted, isFalse);

      final third = parsed.rows[2];
      expect(third.platformUnread, isTrue);
      expect(third.courseKey, '101:202');
      expect(third.courseName, '大学物理');
    },
  );

  test(
    'mergeIncoming preserves existing localRead and linkedManualEntryId',
    () {
      final t1 = DateTime.utc(2030, 5, 1, 1);
      final t2 = DateTime.utc(2030, 5, 2, 1);
      final noticeId = 'cx:notice:${'a' * 64}';
      final initial = CourseNoticeCollection(
        items: [
          CourseNotice(
            id: noticeId,
            courseName: '高等数学',
            title: '旧标题',
            platformUnread: true,
            localRead: true,
            linkedManualEntryId: 'notice-1234',
            lastSyncedAt: t1,
          ),
        ],
      );

      final updated = initial.mergeIncoming([
        CourseNotice(
          id: noticeId,
          courseName: '高等数学',
          title: '新标题',
          platformUnread: true,
          localRead: false,
          lastSyncedAt: t2,
        ),
      ]);

      expect(updated.items.single.title, '新标题');
      expect(updated.items.single.localRead, isTrue);
      expect(updated.items.single.linkedManualEntryId, 'notice-1234');
      expect(updated.unreadCount, 0);
    },
  );

  test(
    'CourseNotice.isSystemReminder partitions verified system reminders while leaving storage unchanged',
    () {
      final t = DateTime.utc(2026, 11, 20, 4);
      CourseNotice makeNotice(
        String id, {
        required String senderName,
        required String title,
        bool localRead = false,
        String? courseId = '1',
        String? clazzId = '10',
      }) => CourseNotice(
        id: id,
        courseId: courseId,
        clazzId: clazzId,
        courseName: '高等数学',
        senderName: senderName,
        title: title,
        localRead: localRead,
        lastSyncedAt: t,
      );

      final sysEnd = makeNotice(
        'cx:notice:${'a'.padLeft(64, '0')}',
        senderName: '学习通知',
        title: '作业结束提醒',
      );
      final sysPrefixHalf = makeNotice(
        'cx:notice:${'b'.padLeft(64, '0')}',
        senderName: '学习通知',
        title: '作业:《高等数学》即将截止',
      );
      final sysPrefixFull = makeNotice(
        'cx:notice:${'c'.padLeft(64, '0')}',
        senderName: '学习通知',
        title: '作业：《高等数学》第三章已发布',
      );
      final examNotice = makeNotice(
        'cx:notice:${'d'.padLeft(64, '0')}',
        senderName: '学习通知',
        title: '期末考试安排',
      );
      final emptySenderSameTitle = makeNotice(
        'cx:notice:${'e'.padLeft(64, '0')}',
        senderName: '',
        title: '作业结束提醒',
      );
      final humanSameTitle = makeNotice(
        'cx:notice:${'f'.padLeft(64, '0')}',
        senderName: '张老师',
        title: '作业结束提醒',
      );

      expect(sysEnd.isSystemReminder, isTrue);
      expect(sysPrefixHalf.isSystemReminder, isTrue);
      expect(sysPrefixFull.isSystemReminder, isTrue);
      expect(examNotice.isSystemReminder, isFalse);
      expect(emptySenderSameTitle.isSystemReminder, isFalse);
      expect(humanSameTitle.isSystemReminder, isFalse);

      final collection = CourseNoticeCollection(
        items: [
          sysEnd,
          sysPrefixHalf,
          sysPrefixFull,
          examNotice,
          emptySenderSameTitle,
          humanSameTitle,
        ],
      );
      expect(
        collection.primaryItems.map((e) => e.id),
        unorderedEquals([
          examNotice.id,
          emptySenderSameTitle.id,
          humanSameTitle.id,
        ]),
      );
      expect(
        collection.systemReminderItems.map((e) => e.id),
        unorderedEquals([sysEnd.id, sysPrefixHalf.id, sysPrefixFull.id]),
      );
      expect(collection.primaryUnreadCount, 3);
      expect(collection.systemReminderUnreadCount, 3);
      expect(collection.unreadCount, 6);

      final decoded = CourseNoticeCollection.decode(collection.encode());
      expect(decoded.items, hasLength(6));
      expect(decoded.primaryUnreadCount, 3);
      expect(decoded.systemReminderUnreadCount, 3);
    },
  );
}
