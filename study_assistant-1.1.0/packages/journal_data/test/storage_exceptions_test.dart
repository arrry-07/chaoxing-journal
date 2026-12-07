import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:test/test.dart';

void main() {
  test('storage exceptions preserve exact message contracts', () {
    const writeErr = LocalStorageWriteException('保存失败');
    expect(writeErr, isA<Exception>());
    expect(writeErr.toString(), '保存失败');

    final leaseErr = LocalStorageLeaseReleaseException('timeout');
    expect(leaseErr, isA<StateError>());
    expect(leaseErr.message, '本机数据已写入，但写租约释放未确认：timeout');

    final mirrorErr = LocalPinMirrorWriteException('disk full');
    expect(mirrorErr, isA<StateError>());
    expect(mirrorErr.message, '置顶已保存，但旧版兼容记录写入未确认：disk full');

    final staleErr = StaleSessionWriteException('账号会话已变化');
    expect(staleErr, isA<StateError>());
    expect(staleErr.message, '账号会话已变化');
  });

  test(
    'CloudSyncSettings typedef binds CloudSyncMetadata and alternateKey',
    () {
      const CloudSyncSettings empty = (metadata: null, alternateKey: false);
      expect(empty.metadata, isNull);
      expect(empty.alternateKey, isFalse);

      final meta = CloudSyncMetadata(
        enabled: true,
        vaultId: 'vault-1',
        lastServerSeq: 0,
      );
      final CloudSyncSettings active = (metadata: meta, alternateKey: true);
      expect(active.metadata, same(meta));
      expect(active.alternateKey, isTrue);
    },
  );
}
