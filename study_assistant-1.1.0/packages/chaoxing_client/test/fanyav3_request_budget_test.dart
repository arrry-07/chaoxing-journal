// Formal-source fixtures intentionally isolate the existing formal request flow.
import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';

void main() {
  test(
    'confirmed V3 session reads each next formal list without repeating page and navigation requests',
    () async {
      var middle = 0, nav = 0, work = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              dynamic data;
              switch (o.uri.path) {
                case '/mycourse/backclazzdata':
                  data = {
                    'courses': [
                      for (final id in ['1', '2', '3'])
                        {'courseId': id, 'clazzId': '4', 'courseName': '课'},
                    ],
                  };
                case '/visit/stucoursemiddle':
                  middle++;
                  data = '<script src="/mooc2-ans-vue/js/fanyav3.js"></script>';
                case '/mooc2-ans/coursemanagev3/stu-base-info':
                  nav++;
                  data = {'status': true, 'navigationList': <Object?>[]};
                case '/mooc-ans/work/api/task':
                  work++;
                  data = {'status': true, 'total': 0, 'data': <Object?>[]};
                default:
                  fail('unexpected');
              }
              h.resolve(
                Response(requestOptions: o, statusCode: 200, data: data),
              );
            },
          ),
        );
      final c = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
      );
      expect(await c.fetchAssignments(), isEmpty);
      expect(c.succeededCourses, 3);
      expect(middle, 1);
      expect(nav, 1);
      expect(work, 3);
      expect(c.requestTimings.values.fold<int>(0, (v, m) => v + m.count), 6);
      expect(c.requestTimings.keys, contains('作业列表'));
      expect(
        c.requestTimings.values.every(
          (m) => m.elapsedMs >= 0 && m.httpFailures == 0,
        ),
        true,
      );
      await c.fetchAssignments();
      expect(c.requestTimings.values.fold<int>(0, (v, m) => v + m.count), 4);
    },
  );
}
