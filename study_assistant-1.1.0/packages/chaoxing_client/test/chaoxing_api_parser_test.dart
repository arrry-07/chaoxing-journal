import 'package:test/test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';

void main() {
  test('conflicting merged-class aliases cannot fall back to content id', () {
    final result = ChaoxingApiParser.parseCourseRefsDetailed({
      'channelList': [
        {
          'content': {
            'course': {'id': '1', 'name': '甲'},
            'id': '9',
            'jclassId': '2',
            'JCLASSID': '3',
          },
        },
        {
          'content': {
            'course': {'id': '4', 'name': '乙'},
            'id': '10',
          },
        },
      ],
    });
    expect(result.refs.map((ref) => ref.clazzId), ['10']);
    expect(result.rejectReasons, {'idAliasConflict': 1});
  });

  for (final classKey in ['classId', 'classid', 'jclassId', 'JcLaSsId']) {
    test('course refs accept $classKey on a course with a child list', () {
      final result = ChaoxingApiParser.parseCourseRefsDetailed({
        'channelList': [
          {
            'content': {
              'CoUrSeId': 7,
              classKey: ' 11 ',
              'courseName': '合成课程',
              'children': <Object?>[],
            },
          },
        ],
      });
      expect(result.refs, hasLength(1));
      expect(
        (result.refs.single.courseId, result.refs.single.clazzId),
        ('7', '11'),
      );
      expect((result.rejected, result.duplicates), (0, 0));
    });
  }

  test('course class takes precedence over joined class', () {
    final refs = ChaoxingApiParser.parseCourseRefs({
      'courses': [
        {
          'courseId': '7',
          'clazzId': '11',
          'jclassId': '99',
          'courseName': '样例',
        },
      ],
    });
    expect(refs.single.clazzId, '11');
  });

  test('nested course permits a distinct content id as the class id', () {
    final result = ChaoxingApiParser.parseCourseRefsDetailed({
      'channelList': [
        for (final id in ['11', '7', ''])
          {
            'content': {
              'id': id,
              'course': {'id': '7', 'name': '样例'},
            },
          },
      ],
    });
    expect(result.refs.single.clazzId, '11');
    expect(result.rejected, 2);
    expect(result.rejectReasons, {'missingClazzId': 2});
  });

  test('course refs reject disagreeing class aliases', () {
    final result = ChaoxingApiParser.parseCourseRefsDetailed({
      'courses': [
        {
          'courseId': '7',
          'clazzId': '11',
          'classid': '12',
          'courseName': '合成课程',
        },
      ],
    });
    expect(result.refs, isEmpty);
    expect(result.rejected, 1);
    expect(result.rejectReasons, {'idAliasConflict': 1});
  });

  test('recurses into course folders and counts malformed leaves only', () {
    const course = {'courseId': '7', 'clazzId': '11', 'courseName': '文件夹内课程'};
    final result = ChaoxingApiParser.parseCourseRefsDetailed({
      'channelList': [
        {
          'content': {
            'folderName': '第一层',
            'children': [
              {
                'courseList': [
                  course,
                  {
                    'content': {
                      'id': '8',
                      'name': '空子列表课程',
                      'clazz': {'id': '12'},
                      'children': <Object?>[],
                    },
                  },
                  {'unexpected': true},
                ],
              },
              {'folderName': '空文件夹', 'channelList': <Object?>[]},
            ],
          },
        },
        course,
      ],
    });
    expect(result.refs.map((course) => course.courseId), ['7', '8']);
    expect(result.refs.map((course) => course.clazzId), ['11', '12']);
    expect(result.refs.map((course) => course.courseName), [
      '文件夹内课程',
      '空子列表课程',
    ]);
    expect(result.duplicates, 1);
    expect(result.rejected, 1);
  });

  test('parses backclazzdata course list', () {
    final courses = ChaoxingApiParser.parseCourseRefs({
      'channelList': [
        {
          'key': 'fallback-class',
          'content': {
            'cpi': 789,
            'clazz': {
              'data': [
                {'id': 222},
              ],
            },
            'course': {
              'data': [
                {'id': 111, 'name': '大学英语'},
              ],
            },
          },
        },
      ],
    });

    expect(courses, hasLength(1));
    expect(courses.first.courseId, '111');
    expect(courses.first.clazzId, '222');
    expect(courses.first.courseName, '大学英语');
    expect(courses.first.cpi, '789');
  });

  test('parses active list homework items into assignments', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 333,
              'nameOne': '章节作业',
              'activeType': 42,
              'status': 1,
              'endTime': '2026-05-07 08:00:00',
            },
            {
              'id': 444,
              'nameOne': '课堂签到',
              'activeType': 2,
              'status': 1,
              'endTime': '2026-05-07 08:00:00',
            },
          ],
        },
      },
      ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
        cpi: '789',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments, hasLength(1));
    expect(assignments.first.id, 'cx:activity:111:222:333');
    expect(assignments.first.title, '章节作业');
    expect(assignments.first.courseName, '大学英语');
    expect(assignments.first.deadlineAt, isNull);
    expect(assignments.first.deadlineTrusted, isFalse);
    expect(assignments.first.submitUrl, isNull);
  });

  test('deduplicates repeated course-class identities', () {
    final parsed = ChaoxingApiParser.parseCourseRefsDetailed({
      'courses': [
        {'courseId': '7', 'clazzId': '11', 'courseName': '课程'},
        {'courseId': '7', 'clazzId': '11', 'courseName': '课程'},
        {'unexpected': true},
      ],
    });
    expect(parsed.refs, hasLength(1));
    expect(parsed.duplicates, 1);
    expect(parsed.rejected, 1);
  });

  test('parses active list exams into assignment items', () {
    final assignments = ChaoxingApiParser.parseActivityExamAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 777,
              'nameOne': '期末考试',
              'activeType': 49,
              'endTime': '2026-06-20 09:30:00',
              'examPlace': '教学楼 A201',
              'examDuration': '120',
            },
            {
              'id': 778,
              'nameOne': '课堂签到',
              'activeType': 2,
              'endTime': '2026-06-20 09:30:00',
            },
          ],
        },
      },
      ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
        cpi: '789',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments, hasLength(1));
    expect(assignments.first.id, 'cx:exam:111:222:777');
    expect(assignments.first.title, '期末考试');
    expect(assignments.first.courseName, '大学英语');
    expect(assignments.first.deadlineAt, DateTime(2026, 6, 20, 9, 30));
    expect(assignments.first.requirementsText, contains('教学楼 A201'));
    expect(assignments.first.requirementsText, contains('120 分钟'));
    expect(assignments.first.status, 'unknown');
    expect(assignments.first.submitUrl, contains('activeId=777'));
  });

  test('list status labels cannot establish personal submission', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 555,
              'nameOne': '互评作业',
              'activeType': 42,
              'status': 2,
              'statusName': '已互评',
              'endTime': '2026-05-07 08:00:00',
            },
            {
              'id': 556,
              'nameOne': '互评作业',
              'activeType': 42,
              'status': 1,
              'statusName': '未完成',
              'endTime': '2026-05-08 08:00:00',
            },
          ],
        },
      },
      ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
        cpi: '789',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments, hasLength(2));
    expect(assignments.first.id, 'cx:activity:111:222:555');
    expect(assignments.every((a) => a.status == 'unknown'), isTrue);
  });

  test('keeps numeric activity lifecycle status unknown', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 888,
              'nameOne': '章节作业',
              'activeType': 42,
              'status': 2,
              'endTime': '2026-05-07 08:00:00',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.status, 'unknown');
    expect(assignments.single.isCompleted, isFalse);
  });

  test(
    'keeps peer review homework when description asks to complete review',
    () {
      final assignments = ChaoxingApiParser.parseActivityAssignments(
        {
          'data': {
            'activeList': [
              {
                'id': 889,
                'nameOne': '互评作业',
                'activeType': 42,
                'status': 1,
                'description': '请在截止前完成互评',
                'endTime': '2026-05-07 08:00:00',
              },
            ],
          },
        },
        const ChaoxingCourseRef(
          courseId: '111',
          clazzId: '222',
          courseName: '大学英语',
        ),
        now: DateTime(2026, 5, 5, 8),
      );

      expect(assignments.single.id, 'cx:activity:111:222:889');
      expect(assignments.single.status, 'unknown');
    },
  );

  test('parses ISO UTC homework deadline as local time', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 890,
              'nameOne': '章节作业',
              'activeType': 42,
              'status': 1,
              'endTime': '2026-06-01T15:59:10.900Z',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.deadlineAt, isNull);
    final deadline = ChaoxingClassroomParser.absoluteTime(
      '2026-06-01T15:59:10.900Z',
    )!;
    expect(deadline.isUtc, isFalse);
    expect(deadline.toUtc(), DateTime.utc(2026, 6, 1, 15, 59, 10, 900));
  });

  test(
    'preserves the instant of an offset deadline across the UTC date boundary',
    () {
      final assignments = ChaoxingApiParser.parseActivityAssignments(
        {
          'activeList': [
            {
              'id': 892,
              'nameOne': '凌晨截止作业',
              'activeType': 42,
              'endTime': '2026-06-02T00:15:10.900+08:00',
            },
          ],
        },
        const ChaoxingCourseRef(
          courseId: '111',
          clazzId: '222',
          courseName: '大学英语',
        ),
        now: DateTime.utc(2026, 5, 5),
      );

      expect(assignments.single.deadlineAt, isNull);
      final deadline = ChaoxingClassroomParser.absoluteTime(
        '2026-06-02T00:15:10.900+08:00',
      )!;
      expect(deadline.isUtc, isFalse);
      expect(deadline.toUtc(), DateTime.utc(2026, 6, 1, 16, 15, 10, 900));
    },
  );

  test('an exam start in the past does not establish personal submission', () {
    final result = ChaoxingApiParser.parseActivityExamAssignments(
      {
        'activeList': [
          {
            'id': '1',
            'name': '考试',
            'startTime': '2026-05-04 09:00',
            'statusName': '已结束',
          },
          {
            'id': '2',
            'name': '考试',
            'startTime': '2026-05-04 09:00',
            'submitStatusName': '已提交',
          },
        ],
      },
      const ChaoxingCourseRef(courseId: '1', clazzId: '2', courseName: '课程'),
      now: DateTime(2026, 5, 5),
    );
    expect(result.map((a) => a.status), ['unknown', 'submitted']);
  });

  test('parses exams that only provide start time', () {
    final assignments = ChaoxingApiParser.parseActivityExamAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 891,
              'nameOne': '期末考试',
              'activeType': 49,
              'startTime': '2026-06-20 09:30:00',
              'examDuration': '120',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.id, 'cx:exam:111:222:891');
    expect(assignments.single.deadlineAt, DateTime(2026, 6, 20, 9, 30));
  });

  group('Phase 3B course directory folder and teacher propagation', () {
    test(
      'recursively inherits innermost parent folderName, splits valid teacherfactor, and filters placeholders',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'content': {
                'folderName': '2026年秋季学期',
                'datatype': 1,
                'children': [
                  {
                    'content': {
                      'folderName': '专业核心课',
                      'children': [
                        {
                          'content': {
                            'clazz': {'id': 201},
                            'course': {
                              'data': [
                                {
                                  'id': 101,
                                  'name': '操作系统',
                                  'teacherfactor': '张老师、李老师 / 暂无 / 10086 / 张老师',
                                },
                              ],
                            },
                          },
                        },
                      ],
                    },
                  },
                ],
              },
            },
            {
              'cataName': '文件夹',
              'folderName': '未标注嵌套空名容器',
              'channelList': [
                {
                  'folderName': '  ',
                  'courseList': [
                    {
                      'courseId': '101',
                      'clazzId': '202',
                      'courseName': '操作系统',
                      'teacherfactor': '王老师, 赵老师',
                    },
                  ],
                },
              ],
            },
          ],
        });

        expect(result.refs, hasLength(2));
        expect(result.refs[0].clazzId, '201');
        expect(result.refs[0].folderName, '专业核心课');
        expect(result.refs[0].teacherNames, ['张老师', '李老师']);

        expect(result.refs[1].clazzId, '202');
        expect(result.refs[1].folderName, '未标注嵌套空名容器');
        expect(result.refs[1].teacherNames, ['王老师', '赵老师']);
      },
    );

    test(
      'drops ambiguous metadata on field drift or conflicting duplicate folders/teachers',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'folderName': '2026春',
              'channelList': [
                {
                  'courseId': '10',
                  'clazzId': '20',
                  'courseName': '多文件夹冲突课',
                  'teacherfactor': '周老师',
                },
                {
                  'courseId': '11',
                  'clazzId': '21',
                  'courseName': '字段漂移课',
                  'teacherfactor': '陈老师',
                  'teacherName': '刘老师',
                },
              ],
            },
            {
              'folderName': '2026秋',
              'channelList': [
                {
                  'courseId': '10',
                  'clazzId': '20',
                  'courseName': '多文件夹冲突课',
                  'teacherfactor': '吴老师',
                },
              ],
            },
            {
              'folderName': '单文件夹保留课容器',
              'channelList': [
                {
                  'courseId': '12',
                  'clazzId': '22',
                  'courseName': '同目录重复课',
                  'teacherfactor': '孙老师',
                },
              ],
            },
            {'courseId': '12', 'clazzId': '22', 'courseName': '同目录重复课'},
          ],
        });

        expect(result.duplicates, 2);
        final conflictCourse = result.refs.singleWhere(
          (c) => c.courseId == '10',
        );
        expect(conflictCourse.folderName, isNull);
        expect(conflictCourse.teacherNames, isEmpty);

        final driftCourse = result.refs.singleWhere((c) => c.courseId == '11');
        expect(driftCourse.teacherNames, isEmpty);

        final retainedCourse = result.refs.singleWhere(
          (c) => c.courseId == '12',
        );
        expect(retainedCourse.folderName, '单文件夹保留课容器');
        expect(retainedCourse.teacherNames, ['孙老师']);
      },
    );

    test(
      'extracts empty-course folder name fallback, clazzName (excluding identical name), and conservative course boundaries',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'name': '2025-2026上',
              'channelList': [
                {
                  'content': {
                    'clazz': {
                      'data': [
                        {'id': 301, 'name': '计科25级(25-26-1)'},
                      ],
                    },
                    'course': {
                      'data': [
                        {
                          'id': 201,
                          'name': '数据结构',
                          'begindate': 1756684800000, // 2025-09-01 UTC
                          'enddate': '2026-01-20',
                        },
                      ],
                    },
                  },
                },
                {
                  'content': {
                    'clazz': {
                      'data': [
                        {'id': 302, 'name': '大学物理'},
                      ],
                    },
                    'course': {
                      'data': [
                        {
                          'id': 202,
                          'name': '大学物理',
                          'begindate': 0,
                          'enddate': '1970-01-01',
                        },
                      ],
                    },
                  },
                },
              ],
            },
          ],
        });

        final c1 = result.refs.singleWhere((c) => c.courseId == '201');
        expect(c1.folderName, '2025-2026上');
        expect(c1.clazzName, '计科25级(25-26-1)');
        expect(c1.courseStartAt, DateTime.utc(2025, 9, 1));
        expect(c1.courseEndAt, DateTime.utc(2026, 1, 20));

        final c2 = result.refs.singleWhere((c) => c.courseId == '202');
        expect(c2.clazzName, isNull);
        expect(c2.courseStartAt, isNull);
        expect(c2.courseEndAt, isNull);
      },
    );

    test(
      'clamps extreme boundary numbers without throwing and falls back past 0/empty boundary candidates',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'content': {
                'clazz': {
                  'data': [
                    {'id': 401, 'name': '极值边界测试班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 301,
                      'name': '数值溢出防护课',
                      'begindate': 99999999999999999,
                      'enddate': 1e18,
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'clazz': {
                  'data': [
                    {'id': 402, 'name': '字符串极大数班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 302,
                      'name': '字符串越界防护课',
                      'begindate': '99999999999999999',
                      'enddate': '1e18',
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'begindate': 1756684800, // 2025-09-01 UTC (seconds)
                'endTime': '2026-01-20',
                'clazz': {
                  'data': [
                    {'id': 403, 'name': '零值回落测试班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 303,
                      'name': '候选键顺序回落课',
                      'begindate': 0,
                      'startTime': '',
                      'enddate': '',
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'clazz': {
                  'data': [
                    {'id': 404, 'name': '空串跳过测试班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 304,
                      'name': '空串回落到startTime课',
                      'begindate': '',
                      'startTime': 1756684800000,
                      'enddate': 0,
                      'endTime': '2026-01-20',
                    },
                  ],
                },
              },
            },
          ],
        });

        expect(result.refs, hasLength(4));

        final c1 = result.refs.singleWhere((c) => c.courseId == '301');
        expect(c1.courseStartAt, isNull);
        expect(c1.courseEndAt, isNull);

        final c2 = result.refs.singleWhere((c) => c.courseId == '302');
        expect(c2.courseStartAt, isNull);
        expect(c2.courseEndAt, isNull);

        final c3 = result.refs.singleWhere((c) => c.courseId == '303');
        expect(c3.courseStartAt, DateTime.utc(2025, 9, 1));
        expect(c3.courseEndAt, DateTime.utc(2026, 1, 20));

        final c4 = result.refs.singleWhere((c) => c.courseId == '304');
        expect(c4.courseStartAt, DateTime.utc(2025, 9, 1));
        expect(c4.courseEndAt, DateTime.utc(2026, 1, 20));
      },
    );

    test(
      'extracts clazz/content/channel createtime, prioritizes clazz.begindate, and never reads template course.createtime',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'createtime': '2025-08-25T08:00:00Z',
              'content': {
                'clazz': {
                  'data': [
                    {'id': 501, 'name': '频道创建时间回落班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 601,
                      'name': '无begindate回落channel创建时间',
                      // Old template creation time must be ignored.
                      'createtime': '2021-02-01T00:00:00Z',
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'createtime': '2026-08-20T00:00:00Z',
                'clazz': {
                  'data': [
                    {
                      'id': 502,
                      'name': 'clazz创建时间优于content',
                      'createtime': '2026-02-20T00:00:00Z',
                    },
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 602,
                      'name': 'clazz.createtime优先生效',
                      'createtime': '2020-01-01T00:00:00Z',
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'createtime': '2025-02-15T00:00:00Z',
                'clazz': {
                  'data': [
                    {
                      'id': 503,
                      'name': 'clazz明确开课时间班',
                      'begindate': '2026-09-01',
                      'createtime': '2026-08-18T00:00:00Z',
                    },
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 603,
                      'name': 'clazz.begindate优先于course.begindate',
                      'begindate': '2024-09-01',
                      'createTime': '2019-09-01T00:00:00Z',
                    },
                  ],
                },
              },
            },
            {
              'content': {
                'clazz': {
                  'data': [
                    {'id': 504, 'name': '仅模板course.createtime班'},
                  ],
                },
                'course': {
                  'data': [
                    {
                      'id': 604,
                      'name': '老模板复用课不应误用course.createtime',
                      'createtime': 1577836800000,
                      'createTime': '2020-03-01T00:00:00Z',
                    },
                  ],
                },
              },
            },
          ],
        });

        expect(result.refs, hasLength(4));

        final c1 = result.refs.singleWhere((c) => c.courseId == '601');
        expect(c1.courseStartAt, DateTime.utc(2025, 8, 25, 8));

        final c2 = result.refs.singleWhere((c) => c.courseId == '602');
        expect(c2.courseStartAt, DateTime.utc(2026, 2, 20));

        final c3 = result.refs.singleWhere((c) => c.courseId == '603');
        expect(c3.courseStartAt, DateTime.utc(2026, 9, 1));

        final c4 = result.refs.singleWhere((c) => c.courseId == '604');
        expect(c4.courseStartAt, isNull);
      },
    );

    test(
      'primary clazzId keeps course even when joined jclassId alias conflicts',
      () {
        final result = ChaoxingApiParser.parseCourseRefsDetailed({
          'channelList': [
            {
              'content': {
                'courseId': '101',
                'clazzId': '202',
                'jclassId': '303',
                'jclassid': '404',
                'courseName': '主班号明确课',
              },
            },
          ],
        });

        expect(result.rejected, 0);
        expect(result.refs.single.courseId, '101');
        expect(result.refs.single.clazzId, '202');
      },
    );
  });
}
