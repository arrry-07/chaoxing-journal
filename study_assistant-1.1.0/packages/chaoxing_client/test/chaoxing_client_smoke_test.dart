import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:test/test.dart';

void main() {
  test('pure chaoxing_client constructs and parses without Flutter', () {
    final client = ChaoxingLocalClient();
    expect(client.enableExams, isTrue);
    expect(
      ChaoxingExamParser.noticeLocation('考试地点：综合教学楼 B-102'),
      '综合教学楼 B-102',
    );
  });
}
