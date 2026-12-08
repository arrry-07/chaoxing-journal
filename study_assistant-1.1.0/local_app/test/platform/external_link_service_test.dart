import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';

import '../support/pigeon_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => PigeonMockRegistry.mockExternalLinks(null));

  test('external platform errors produce a recoverable false result', () async {
    PigeonMockRegistry.mockExternalLinks((_, _) {
      throw PlatformException(code: 'no_handler');
    });
    expect(
      await ExternalLinkService().openUrl('https://chaoxing.com/'),
      isFalse,
    );
  });
  test(
    'feedback email uses the external-link bridge and returns launch status',
    () async {
      final calls = <(String, List<Object?>)>[];
      PigeonMockRegistry.mockExternalLinks((method, args) {
        calls.add((method, args));
        return true;
      });

      final opened = await ExternalLinkService().composeFeedbackEmail(
        '主题 & 版本',
        '问题：中文换行\n特殊字符 &?%+#',
      );

      expect(opened, isTrue);
      expect(calls.single.$1, 'composeFeedbackEmail');
      expect(calls.single.$2, ['主题 & 版本', '问题：中文换行\n特殊字符 &?%+#']);
    },
  );
  test('feedback email platform failures return false', () async {
    for (final error in <Object>[
      PlatformException(code: 'no_handler'),
      MissingPluginException('missing'),
    ]) {
      PigeonMockRegistry.mockExternalLinks((_, _) {
        throw error;
      });
      expect(
        await ExternalLinkService().composeFeedbackEmail('主题', '正文'),
        isFalse,
      );
    }
  });
  const homework =
      'https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?workId=3&enc=a%2Bb';
  for (final appSupported in [true, false]) {
    test(
      'homework only opens Chaoxing and never silently launches browser: $appSupported',
      () async {
        final calls = <(String, List<Object?>)>[];
        PigeonMockRegistry.mockExternalLinks((method, args) {
          calls.add((method, args));
          return method == 'openChaoxingAssignment' ? appSupported : true;
        });
        final result = await ExternalLinkService().openAssignment(homework);
        expect(
          result,
          appSupported
              ? AssignmentLaunchTarget.chaoxing
              : AssignmentLaunchTarget.unavailable,
        );
        expect(calls.map((c) => c.$1), ['openChaoxingAssignment']);
        expect(calls.every((c) => c.$2.single == homework), isTrue);
      },
    );
  }
}
