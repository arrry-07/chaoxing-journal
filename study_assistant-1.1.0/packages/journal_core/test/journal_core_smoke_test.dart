import 'package:journal_core/journal_core.dart';
import 'package:test/test.dart';

void main() {
  test('pure journal_core text and config entrypoints run under dart test', () {
    expect(ChaoxingHtmlText.decodeEntities('&amp;&lt;ok&gt;'), '&<ok>');
    expect(ExamNoticeText.noticeLocation('考试地点：理科楼 A-201'), '理科楼 A-201');
    expect(BuildEnvConfig.perfDiagnostics, isFalse);
  });
}
