// Architecture & storage-layer static guard suite.
//
// 「存储键必须登记」三层防线分工与各自盲区（P2.6）：
// - 第 1 层（本文件静态词法 + 导入范围守卫）：禁止 `StorageKeyRegistry` 之外出现已登记物理键
//   字符串字面量（含相邻/`+` 字面量拼接与从固定键插值/拼接派生新键），将 `package:shared_preferences`
//   直接导入限制在 `lib/src/local/` 9 个存储实现/编解码文件与 `lib/src/demo/demo_memory_storage.dart`
//   （9+1 文件），并在单文件内拦截常见未登记键直传、方法 tear-off 与 1～2 层同文件位置 `String`
//   形参包装调用（含 4 份历史复审样例自测）。本层不做 AST 类型解析或跨过程数据流求值；辅助函数选错
//   与键经变量/集合/回调间接传入不由正则负责，交由第 2、3 层在调试与测试期保证（本层盲区见下 1–5）。
// - 第 2 层（`packages/journal_data` `StorageKeyRegistry.singleRecoveryBackupOf` /
//   `historyRecoveryBackupsOf` 调试期 `assert`）：在 debug / `dart test` / `flutter test`
//   下校验传入主键确已登记对应的单份或历史恢复副本种类（`singleBackupOnly` /
//   `singleAndHistoryBackups`），选错辅助函数或传入未登记键立即抛带主键名的 `AssertionError`；
//   Release 构建不执行 `assert`，生产运行行为零改动。盲区：仅在启用断言且该调用路径被执行时触发，
//   不覆盖绕过这两个辅助函数直接传入 `SharedPreferences` 的键变量。
// - 第 3 层（`test/local/storage_key_runtime_registration_test.dart` 运行时键子集测试）：
//   驱动各生产仓储代表性公开写入口、损坏槽位单份/历史恢复入口（含 `course_refs` 损坏恢复反例与
//   10 个 `singleAndHistoryBackups` 主键双波损坏恢复）、云同步/设置 CAS 提交、切号归档与未核实
//   活跃副本、整号备份恢复及 `DemoDataCatalog` 全 20 组场景×主题初始化，在各检查点取样断言内存
//   `SharedPreferences.getKeys()` 当前仍存在的键集合必须是 `StorageKeyRegistry.allSpecs`
//   展开键（固定/副本槽位或 4 个 `dynamicMapPrefix` 的非空后缀键）的子集，兜底拦截被测路径在取样时刻
//   仍留存的变量间接传键、集合遍历与辅助函数选错。盲区：① 仅观察取样时刻仍存在的键，单次调用或两次取样
//   之间写入又在取样前删除的瞬态键不会被 `getKeys()` 捕获；② 仅覆盖此专测实际投喂的分支——平台故障中途
//   回滚由 `repository_behavior_contract_test.dart`（`CT-09`、`CT-10`）覆盖，超过 4 MiB 损坏切号
//   检查点的 `checkpoint_backup_unavailable` 标记与带指纹 `clearCloudCheckpointRecoveryBackup`
//   由 `test/services/local_assignment_repository_test.dart`（`oversized damage enters a durable
//   and clearable recovery state`）覆盖；四个已登记旧兼容槽位（`local_assignments`、`local_last_sync_at`、
//   `local_hidden_completed_assignment_ids`、`deadline_channel_v2_auto_migrated_v1`）在恢复含旧字段
//   的账号归档/检查点时仍会由 `_restoreScope` 回写（此专测未投喂该旧归档），而退役清扫槽位
//   （`historical_sweep_state_v1` 及两个恢复副本）与 `journal_account_switch_recovery_scopes` 在当前
//   Dart 侧仅删除或只读清理，不产生新写入；③ 纯读路径（如只读回调）不落盘新键故不改变 `getKeys()`，动态前缀
//   仅校验后缀非空而不校验后缀业务语义或值类型；④ Android Kotlin 原生侧写键（如 `ReminderClickRouter.kt`
//   写入 `flutter.notification_click_missing_v1`）运行时行为由设备/模拟器 `androidTest`
//   （`ReminderClickRoutingTest.kt`）验证，`scripts/run_android_tests.py --local-fast` 仅运行宿主单测、
//   编译 `androidTest` Kotlin（`:app:compileDebugAndroidTestKotlin`）与 `lintDebug`，不执行该设备用例。
//
// 本文件正则静态守卫已知限制（以下部分写法本仓现有代码已在已登记键集合上安全使用，如高阶回调读取）：
// 1. 与集合等常用类型重名的 `get` / `remove` / `containsKey` 仅在当前文件已识别的
//    `SharedPreferences` 变量（含同文件简单别名）及 `SharedPreferences.getInstance()` 接收者上
//    检查；若将实例抹为 `dynamic` / `Object` 形参或类型转换（如 `(prefs as dynamic).remove(...)`）、
//    经自定义工厂/getter 返回值直接调用这三个重名方法，或对上述未识别接收者取这三个方法的
//    tear-off 再经 `Function.apply` 调用，守卫不追踪接收者静态类型（其余 10 个 `getBool`..
//    `setStringList` 独有方法名不依赖接收者形态，调用与 tear-off 均会命中）。
// 2. 跨文件/跨类包装、深层同文件包装及变量/高阶回调间接传键：同文件函数对把位置 `String` 形参
//    原样作为 `SharedPreferences` 首个键实参透传的 1～2 层包装（`H1 -> prefs`、`H2 -> H1 -> prefs`）
//    校验本文件调用点；若达 3 层及以上同文件包装、跨文件/跨类调用、使用命名/重排形参、先把键绑定到
//    局部变量/集合元素/循环变量/对象字段再调用 `SharedPreferences`，或将含 `SharedPreferences`
//    调用的函数作为高阶回调传入（如本仓 `local_assignment_repository.dart`
//    `commitCloudSettingsSnapshot` 将读取 `prefs.get(key)` 的 `changed` 传给 `keys.any(changed)`
//    与 `keys.where(changed)`），单文件词法扫描不做跨过程或集合元素求值。其中在取样时刻仍留存的写路径
//    交由第 3 层运行时键子集测试兜底；瞬态写入后在取样前删除的键，以及高阶纯读回调的集合混入未登记且
//    非既有键名字面量且不触发写入的情形，属于静态与运行时取样子集测试的共同盲区。
// 3. 不直接触发 `SharedPreferences` 调用的运行时字符串运算：在非 `SharedPreferences` 调用点
//    （如普通 `Map` 构造）仅扫描字符串字面量、相邻/`+` 字面量拼接与同文件简单常量插值/`+` 组装；
//    若通过 `List.join`、`String.fromCharCodes`、`substring`、`replaceAll` 等运行时方法在普通
//    `Map` 中拼出键名且不经过本文件已识别的 `SharedPreferences` 调用点，静态守卫不求值（被第 3 层
//    执行到且在取样时刻仍留存的初始化/写路径会在运行时子集断言中核对）。
// 4. 4 个已登记动态前缀（`'$prefix$suffix'`）的后缀运行时取值域：静态守卫强制前缀必须来自注册表
//    4 个动态前缀常量或其别名且前后不得夹带额外字面量字符，但不对后缀表达式自身的运行时字符串内容
//    做静态取值白名单校验（第 3 层在运行时校验后缀非空）。
// 5. 恢复副本辅助函数的最终派生键：静态守卫对 `StorageKeyRegistry.singleRecoveryBackupOf(arg)`
//    与 `historyRecoveryBackupsOf(arg)` 仅递归确认主键实参 `arg` 已登记，不静态查表校验该主键的
//    `RecoveryCompanionKind` 是否声明了单份或历史副本槽位；选错辅助函数由第 2 层调试期 `assert`
//    与第 3 层运行时键子集测试拦截。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';

void main() {
  final appRoot = Directory.current;
  final workspaceRoot = appRoot.parent;
  final repoRoot = workspaceRoot.parent;
  final libDir = Directory('${appRoot.path}/lib');
  final testDir = Directory('${appRoot.path}/test');
  final packagesDir = Directory('${workspaceRoot.path}/packages');
  final purePackageDirs = <String, Directory>{
    'journal_core': Directory('${packagesDir.path}/journal_core'),
    'chaoxing_client': Directory('${packagesDir.path}/chaoxing_client'),
    'campus_client': Directory('${packagesDir.path}/campus_client'),
    'journal_data': Directory('${packagesDir.path}/journal_data'),
  };
  final workspaceLibDirs = <String, Directory>{
    'local_app': libDir,
    for (final entry in purePackageDirs.entries)
      entry.key: Directory('${entry.value.path}/lib'),
  };
  final kotlinDir = Directory(
    '${appRoot.path}/android/app/src/main/kotlin/com/example/studyassistant',
  );
  final migrationsDir = Directory('${repoRoot.path}/supabase/migrations');

  final directivePattern = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  final partPattern = RegExp(
    r'''^\s*part\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  final partOfPattern = RegExp(
    r'''^\s*part\s+of\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  String normalizeRel(File file, Directory base) {
    final full = file.absolute.uri.normalizePath().toFilePath();
    final root = base.absolute.uri.normalizePath().toFilePath();
    return full
        .substring(root.length)
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/'), '');
  }

  File? resolveLibTarget(File sourceFile, String uriText) {
    if (uriText.startsWith('dart:')) return null;
    if (uriText.startsWith('package:')) {
      const prefix = 'package:study_assistant_mobile/';
      if (!uriText.startsWith(prefix)) return null;
      return File('${libDir.path}/${uriText.substring(prefix.length)}');
    }
    return File.fromUri(sourceFile.absolute.uri.resolve(uriText));
  }

  test('lib/ has zero file-level import/export cycles across libraries', () {
    final allDart = libDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    final partToOwner = <String, String>{};
    final contentsByRel = <String, (File, String)>{};
    for (final file in allDart) {
      final rel = normalizeRel(file, libDir);
      final content = file.readAsStringSync();
      contentsByRel[rel] = (file, content);
      for (final match in partPattern.allMatches(content)) {
        final partFile = resolveLibTarget(file, match.group(1)!);
        if (partFile != null && partFile.existsSync()) {
          partToOwner[normalizeRel(partFile, libDir)] = rel;
        }
      }
    }

    final graph = <String, Set<String>>{};
    for (final entry in contentsByRel.entries) {
      final rel = entry.key;
      final (file, content) = entry.value;
      if (partOfPattern.hasMatch(content)) continue;
      final edges = graph.putIfAbsent(rel, () => <String>{});
      for (final match in directivePattern.allMatches(content)) {
        final target = resolveLibTarget(file, match.group(1)!);
        if (target == null || !target.existsSync()) continue;
        final targetRel = normalizeRel(target, libDir);
        final ownerRel = partToOwner[targetRel] ?? targetRel;
        if (ownerRel != rel) edges.add(ownerRel);
      }
    }

    var index = 0;
    final indices = <String, int>{};
    final lowlink = <String, int>{};
    final stack = <String>[];
    final onStack = <String>{};
    final cycles = <List<String>>[];

    void strongConnect(String v) {
      indices[v] = index;
      lowlink[v] = index;
      index++;
      stack.add(v);
      onStack.add(v);

      for (final w in graph[v] ?? const <String>{}) {
        if (!indices.containsKey(w)) {
          strongConnect(w);
          final nextLow = lowlink[w]!;
          if (nextLow < lowlink[v]!) lowlink[v] = nextLow;
        } else if (onStack.contains(w)) {
          final nextIdx = indices[w]!;
          if (nextIdx < lowlink[v]!) lowlink[v] = nextIdx;
        }
      }

      if (lowlink[v] == indices[v]) {
        final component = <String>[];
        while (true) {
          final w = stack.removeLast();
          onStack.remove(w);
          component.add(w);
          if (w == v) break;
        }
        if (component.length > 1) {
          cycles.add(component..sort());
        }
      }
    }

    for (final node in graph.keys) {
      if (!indices.containsKey(node)) strongConnect(node);
    }

    expect(
      cycles,
      isEmpty,
      reason: 'Found circular library dependencies in lib/: $cycles',
    );
  });

  test(
    'src/domain/ domain slices have zero circular dependencies (Tarjan SCC == 1) and God-class stores stay deleted',
    () {
      for (final deletedRel in const <String>[
        'src/services/assignment_store.dart',
        'src/services/assignment_store_foreground_sync.dart',
        'src/services/assignment_store_personal.dart',
        'src/services/assignment_store_reminders.dart',
        'src/services/assignment_store_session.dart',
        'src/services/assignment_store_sync.dart',
        'src/services/campus_store.dart',
        'src/services/app_update_controller.dart',
        'src/services/local_record_query.dart',
      ]) {
        expect(
          File('${libDir.path}/$deletedRel').existsSync(),
          isFalse,
          reason: 'Retired monolith file reappeared: $deletedRel',
        );
      }

      List<List<String>> tarjanSccs(Map<String, Set<String>> graph) {
        var nextIndex = 0;
        final indices = <String, int>{};
        final lowlink = <String, int>{};
        final stack = <String>[];
        final onStack = <String>{};
        final sccs = <List<String>>[];

        void strongConnect(String v) {
          indices[v] = nextIndex;
          lowlink[v] = nextIndex;
          nextIndex++;
          stack.add(v);
          onStack.add(v);

          for (final w in graph[v] ?? const <String>{}) {
            if (!graph.containsKey(w)) continue;
            if (!indices.containsKey(w)) {
              strongConnect(w);
              if (lowlink[w]! < lowlink[v]!) lowlink[v] = lowlink[w]!;
            } else if (onStack.contains(w)) {
              if (indices[w]! < lowlink[v]!) lowlink[v] = indices[w]!;
            }
          }

          if (lowlink[v] == indices[v]) {
            final component = <String>[];
            while (true) {
              final w = stack.removeLast();
              onStack.remove(w);
              component.add(w);
              if (w == v) break;
            }
            sccs.add(component..sort());
          }
        }

        for (final node in graph.keys) {
          if (!indices.containsKey(node)) strongConnect(node);
        }
        return sccs;
      }

      // Guard self-check: verify Tarjan helper catches a synthetic 2-node cycle.
      final syntheticCycles = tarjanSccs(<String, Set<String>>{
        'a': <String>{'b'},
        'b': <String>{'a'},
        'c': <String>{'a'},
      }).where((c) => c.length > 1).toList();
      expect(
        syntheticCycles,
        equals(<List<String>>[
          <String>['a', 'b'],
        ]),
      );

      String domainSliceOf(String rel) {
        assert(rel.startsWith('src/domain/'));
        final rest = rel.substring('src/domain/'.length);
        final slash = rest.indexOf('/');
        return slash == -1 ? 'root:$rest' : 'slice:${rest.substring(0, slash)}';
      }

      final domainDir = Directory('${libDir.path}/src/domain');
      expect(domainDir.existsSync(), isTrue);
      final domainFiles = domainDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList();
      expect(domainFiles, isNotEmpty);

      final fileGraph = <String, Set<String>>{};
      final sliceGraph = <String, Set<String>>{};
      final selfLoops = <String>[];

      for (final file in domainFiles) {
        final src = normalizeRel(file, libDir);
        final content = file.readAsStringSync();
        if (partOfPattern.hasMatch(content)) continue;
        final srcSlice = domainSliceOf(src);
        final fileEdges = fileGraph.putIfAbsent(src, () => <String>{});
        final sliceEdges = sliceGraph.putIfAbsent(srcSlice, () => <String>{});
        for (final match in directivePattern.allMatches(content)) {
          final target = resolveLibTarget(file, match.group(1)!);
          if (target == null || !target.existsSync()) continue;
          final dst = normalizeRel(target, libDir);
          if (!dst.startsWith('src/domain/')) continue;
          if (dst == src) {
            selfLoops.add(src);
            continue;
          }
          fileEdges.add(dst);
          final dstSlice = domainSliceOf(dst);
          if (dstSlice != srcSlice) {
            sliceEdges.add(dstSlice);
          }
        }
      }

      expect(
        selfLoops,
        isEmpty,
        reason: 'Self-imports in src/domain/: $selfLoops',
      );
      final fileSccs = tarjanSccs(fileGraph);
      final fileCycles = fileSccs.where((scc) => scc.length != 1).toList();
      expect(
        fileCycles,
        isEmpty,
        reason: 'Domain file SCC != 1 (cycle detected): $fileCycles',
      );

      final sliceSccs = tarjanSccs(sliceGraph);
      final sliceCycles = sliceSccs.where((scc) => scc.length != 1).toList();
      expect(
        sliceCycles,
        isEmpty,
        reason:
            'Cross-domain controller slice SCC != 1 (cycle detected): $sliceCycles',
      );
    },
  );

  test('JournalControllers scope adapters stay in cohesive part files', () {
    const adapters = <String, String>{
      '_SessionScopeAdapter': 'journal_controllers_session_scope.dart',
      '_DisplayScopeAdapter': 'journal_controllers_display_scope.dart',
      '_SyncScopeAdapter': 'journal_controllers_sync_scope.dart',
      '_ReminderScopeAdapter': 'journal_controllers_reminder_scope.dart',
      '_CloudSyncScopeAdapter': 'journal_controllers_cloud_sync_scope.dart',
      '_HomeScopeAdapter': 'journal_controllers_home_scope.dart',
      '_CourseCatalogScopeAdapter':
          'journal_controllers_course_catalog_scope.dart',
      '_ManualNotebookScopeAdapter':
          'journal_controllers_manual_notebook_scope.dart',
    };
    final rootSource = File(
      '${libDir.path}/src/domain/journal_controllers.dart',
    ).readAsStringSync();
    for (final entry in adapters.entries) {
      final partSource = File('${libDir.path}/src/domain/${entry.value}');
      expect(partSource.existsSync(), isTrue, reason: entry.value);
      final source = partSource.readAsStringSync();
      expect(source, contains("part of 'journal_controllers.dart';"));
      expect(source, contains('class ${entry.key}'));
      expect(rootSource, isNot(contains('class ${entry.key}')));
    }
  });

  test('lib/ respects layered module DAG boundaries (ADR-0001)', () {
    const allowedLocalToServices = <String>{};
    expect(allowedLocalToServices, isEmpty);

    final violations = <String>[];
    final allDart = libDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final file in allDart) {
      final src = normalizeRel(file, libDir);
      final content = file.readAsStringSync();
      if (partOfPattern.hasMatch(content)) continue;
      for (final match in directivePattern.allMatches(content)) {
        final rawUri = match.group(1)!;
        if (src.startsWith('src/features/') && rawUri.startsWith('package:')) {
          final pkg = rawUri.substring('package:'.length).split('/').first;
          const allowedFeaturePackages = <String>{
            'flutter',
            'go_router',
            'intl',
            'dio',
            'journal_core',
            'study_assistant_mobile',
          };
          if (!allowedFeaturePackages.contains(pkg)) {
            violations.add(
              'features forbidden package import: $src -> $rawUri',
            );
          }
        }
        final target = resolveLibTarget(file, rawUri);
        if (target == null || !target.existsSync()) continue;
        final dst = normalizeRel(target, libDir);

        if (dst.startsWith('src/bootstrap/') &&
            src != 'main.dart' &&
            !src.startsWith('src/bootstrap/')) {
          violations.add('bootstrap forbidden importer: $src -> $dst');
        }
        if (src.startsWith('src/models/') && !dst.startsWith('src/models/')) {
          violations.add('models upward edge: $src -> $dst');
        }
        if (src.startsWith('src/local/') &&
            !dst.startsWith('src/models/') &&
            !dst.startsWith('src/local/') &&
            !allowedLocalToServices.contains('$src->$dst')) {
          violations.add('local forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/platform/') &&
            !dst.startsWith('src/platform/')) {
          violations.add('platform forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/domain/')) {
          final allowedDomainDst =
              dst.startsWith('src/domain/') ||
              dst.startsWith('src/platform/') ||
              dst.startsWith('src/models/') ||
              dst.startsWith('src/services/') ||
              dst == 'src/app/app_version.dart';
          if (!allowedDomainDst) {
            violations.add('domain forbidden edge: $src -> $dst');
          }
        }
        if (src.startsWith('src/services/') &&
            !dst.startsWith('src/models/') &&
            !dst.startsWith('src/local/') &&
            !dst.startsWith('src/platform/') &&
            !dst.startsWith('src/services/') &&
            dst != 'src/app/app_version.dart') {
          violations.add('services forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/app/')) {
          if (dst.startsWith('src/local/')) {
            violations.add('app -> local bypass: $src -> $dst');
          }
          if (dst.startsWith('src/navigation/')) {
            violations.add('app -> navigation upward edge: $src -> $dst');
          }
          if (dst.startsWith('src/features/') &&
              !dst.startsWith('src/features/widgets/')) {
            violations.add('app -> screen forbidden edge: $src -> $dst');
          }
        }
        if (src.startsWith('src/navigation/') && dst.startsWith('src/local/')) {
          violations.add('navigation -> local bypass: $src -> $dst');
        }
        if (src.startsWith('src/features/')) {
          final allowedFeatureDst =
              dst.startsWith('src/features/') ||
              dst.startsWith('src/app/') ||
              dst.startsWith('src/domain/scope/') ||
              (src.startsWith('src/features/debug/') &&
                  dst.startsWith('src/demo/'));
          if (!allowedFeatureDst) {
            violations.add('features forbidden edge: $src -> $dst');
          }
          if (src.startsWith('src/features/widgets/') &&
              dst.startsWith('src/features/') &&
              !dst.startsWith('src/features/widgets/')) {
            violations.add('widgets -> screen upward edge: $src -> $dst');
          }
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('pure Dart packages stay Flutter-free and respect package DAG', () {
    const forbiddenPureDeps = {
      'flutter',
      'flutter_localizations',
      'flutter_test',
      'flutter_lints',
      'flutter_secure_storage',
      'flutter_local_notifications',
      'go_router',
      'home_widget',
      'path_provider',
      'shared_preferences',
    };
    const allowedInternalDeps = <String, Set<String>>{
      'journal_core': <String>{},
      'chaoxing_client': {'journal_core'},
      'campus_client': {'journal_core'},
      'journal_data': {'journal_core'},
    };
    final internalPkgNames = {
      'study_assistant_mobile',
      ...purePackageDirs.keys,
    };

    final violations = <String>[];
    for (final entry in purePackageDirs.entries) {
      final pkgName = entry.key;
      final pkgDir = entry.value;
      final pubspecFile = File('${pkgDir.path}/pubspec.yaml');
      expect(pubspecFile.existsSync(), isTrue, reason: '$pkgName pubspec.yaml');
      final pubspec = pubspecFile.readAsStringSync();
      if (!RegExp(
        r'^\s*resolution:\s*workspace\s*$',
        multiLine: true,
      ).hasMatch(pubspec)) {
        violations.add('$pkgName/pubspec.yaml missing resolution: workspace');
      }
      for (final forbidden in forbiddenPureDeps) {
        if (RegExp(
          '^\\s*${RegExp.escape(forbidden)}\\s*:',
          multiLine: true,
        ).hasMatch(pubspec)) {
          violations.add('$pkgName/pubspec.yaml forbids dependency $forbidden');
        }
      }
      final pkgLib = Directory('${pkgDir.path}/lib');
      for (final file
          in pkgLib
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '$pkgName/${normalizeRel(file, pkgLib)}';
        final text = file.readAsStringSync();
        for (final match in directivePattern.allMatches(text)) {
          final uri = match.group(1)!;
          if (!uri.startsWith('package:')) continue;
          final targetPkg = uri.substring('package:'.length).split('/').first;
          if (forbiddenPureDeps.contains(targetPkg)) {
            violations.add('$rel imports forbidden Flutter/plugin $uri');
          }
          if (internalPkgNames.contains(targetPkg) &&
              targetPkg != pkgName &&
              !allowedInternalDeps[pkgName]!.contains(targetPkg)) {
            violations.add('$rel violates package DAG: $pkgName -> $targetPkg');
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('Pigeon contracts and DeadlineChannelIds match Android Kotlin SSOT', () {
    // 1. Zero raw 'study_assistant/...' strings or hand-written MethodChannel
    // usage in workspace lib/ or Android main Kotlin.
    final rawChannelLiteral = RegExp(r'''['"]study_assistant/[a-z0-9_]+['"]''');
    final dartMethodChannel = RegExp(
      r'\bMethodChannel\s*\(|\.\s*invoke(?:List|Map)?Method\b',
    );
    final ktMethodChannel = RegExp(
      r'\bMethodChannel\b|\bMethodCall\b|\bsetMethodCallHandler\b',
    );
    final rawChannelLeaks = <String>[];
    final methodChannelLeaks = <String>[];
    for (final entry in workspaceLibDirs.entries) {
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        final text = file.readAsStringSync();
        if (rawChannelLiteral.hasMatch(text)) {
          rawChannelLeaks.add(rel);
        }
        if (dartMethodChannel.hasMatch(text)) {
          methodChannelLeaks.add(rel);
        }
      }
    }
    for (final file
        in kotlinDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.kt'))) {
      final rel = 'android/kotlin/${normalizeRel(file, kotlinDir)}';
      final text = file.readAsStringSync();
      if (rawChannelLiteral.hasMatch(text)) {
        rawChannelLeaks.add(rel);
      }
      if (ktMethodChannel.hasMatch(text)) {
        methodChannelLeaks.add(rel);
      }
    }
    expect(
      rawChannelLeaks,
      isEmpty,
      reason: 'Raw study_assistant/* channel strings must be retired',
    );
    expect(
      methodChannelLeaks,
      isEmpty,
      reason: 'Use generated Pigeon APIs instead of hand-written MethodChannel',
    );

    // 2. Pigeon schema manifest, generated Dart/Kotlin outputs, and BinaryMessenger-only (no JNI).
    const expectedSchemas = {
      'background_reminders.dart',
      'background_worker.dart',
      'credentials_and_keys.dart',
      'files_and_backup.dart',
      'interaction_and_migration.dart',
      'permissions_and_links.dart',
    };
    const expectedDartGenerated = {
      'background_reminders.g.dart',
      'background_worker.g.dart',
      'credentials_and_keys.g.dart',
      'files_and_backup.g.dart',
      'interaction_and_migration.g.dart',
      'permissions_and_links.g.dart',
    };
    const expectedKotlinGenerated = {
      'BackgroundRemindersPigeon.g.kt',
      'BackgroundWorkerPigeon.g.kt',
      'CredentialsAndKeysPigeon.g.kt',
      'FilesAndBackupPigeon.g.kt',
      'InteractionAndMigrationPigeon.g.kt',
      'PermissionsAndLinksPigeon.g.kt',
    };
    final pigeonsDir = Directory('${appRoot.path}/pigeons');
    final generatedDartDir = Directory(
      '${appRoot.path}/lib/src/platform/generated',
    );
    final generatedKotlinDir = Directory('${kotlinDir.path}/pigeon');
    final actualSchemas = pigeonsDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    final actualDartGenerated = generatedDartDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    final actualKotlinGenerated = generatedKotlinDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    expect(actualSchemas, expectedSchemas);
    expect(actualDartGenerated, expectedDartGenerated);
    expect(actualKotlinGenerated, expectedKotlinGenerated);
    for (final schemaName in expectedSchemas) {
      final text = File('${pigeonsDir.path}/$schemaName').readAsStringSync();
      expect(
        text,
        isNot(contains('useJni')),
        reason:
            '$schemaName must stay on pigeon 27.3.0 standard BinaryMessenger mode (no useJni parameter)',
      );
    }
    for (final generatedName in expectedDartGenerated) {
      final text = File(
        '${generatedDartDir.path}/$generatedName',
      ).readAsStringSync();
      expect(
        text,
        isNot(contains('package:jni')),
        reason: '$generatedName must not depend on JNI bindings',
      );
    }

    // 2b. Headless background worker must never attach foreground-only campus credentials.
    final workerKt = File(
      '${kotlinDir.path}/FlutterCheckWorker.kt',
    ).readAsStringSync();
    expect(workerKt, isNot(contains('CampusCredentialVault')));
    expect(workerKt, isNot(contains('CampusCredentialsHostApi')));

    // 3. Exact 1-to-1 equality between DeadlineChannelIds and DeadlineChannelPolicy.kt.
    final ktPolicyText = File(
      '${kotlinDir.path}/DeadlineChannelPolicy.kt',
    ).readAsStringSync();
    final ktChannelIds = RegExp(
      r'const val CHANNEL_\w+\s*=\s*"([^"]+)"',
    ).allMatches(ktPolicyText).map((m) => m.group(1)!).toSet();
    expect(ktChannelIds, {
      DeadlineChannelIds.assignment,
      DeadlineChannelIds.assignmentV2,
      DeadlineChannelIds.assignmentV3,
      DeadlineChannelIds.assignmentSilent,
      DeadlineChannelIds.assignmentUpdates,
      DeadlineChannelIds.assignmentUpdatesV2,
      DeadlineChannelIds.assignmentUpdatesV3,
      DeadlineChannelIds.summary,
      DeadlineChannelIds.summaryV2,
      DeadlineChannelIds.summaryV3,
      DeadlineChannelIds.manual,
      DeadlineChannelIds.manualV2,
      DeadlineChannelIds.manualV3,
    });
  });

  test(
    'cross-language reminder policies and Supabase SQL contracts stay aligned',
    () {
      // 1. DaytimeCheckPolicy <-> NativeReminderPolicy.kt
      final nativeReminderKt = File(
        '${kotlinDir.path}/NativeReminderPolicy.kt',
      ).readAsStringSync();
      expect(
        nativeReminderKt,
        contains(
          'const val DAYTIME_START_HOUR = ${DaytimeCheckPolicy.startHour}',
        ),
      );
      expect(
        nativeReminderKt,
        contains(
          'const val DEFAULT_DAYTIME_INTERVAL_MINUTES = '
          '${DaytimeCheckPolicy.defaultIntervalMinutes}',
        ),
      );

      // 2. DeadlineQuietHoursPolicy / DeadlineUrgencyPolicy <-> DeadlineQuietHoursPolicy.kt
      final quietKt = File(
        '${kotlinDir.path}/DeadlineQuietHoursPolicy.kt',
      ).readAsStringSync();
      expect(
        quietKt,
        contains(
          'QUIET_START_MINUTE = ${DeadlineQuietHoursPolicy.quietStartHour} * 60 + '
          '${DeadlineQuietHoursPolicy.quietStartMinute}',
        ),
      );
      expect(
        quietKt,
        contains(
          'QUIET_END_MINUTE = ${DeadlineQuietHoursPolicy.quietEndHour} * 60 + '
          '${DeadlineQuietHoursPolicy.quietEndMinute}',
        ),
      );
      expect(
        quietKt,
        contains(
          'MORNING_CRITICAL_END_HOUR = '
          '${DeadlineUrgencyPolicy.morningCriticalEndHour}',
        ),
      );
      expect(
        quietKt,
        contains(
          'URGENT_BREAKTHROUGH_MAX_MINUTES = '
          '${DeadlineQuietHoursPolicy.urgentBreakthroughMaxMinutes}L',
        ),
      );

      // 3. Cloud Sync Dart constants <-> Supabase SQL migrations
      final manualSql = File(
        '${migrationsDir.path}/202612010001_cloud_sync_manual_entries.sql',
      ).readAsStringSync();
      final settingsSql = File(
        '${migrationsDir.path}/202612020001_cloud_sync_settings.sql',
      ).readAsStringSync();
      expect(manualSql, contains('not between 1 and $cloudSyncPushLimit'));
      expect(
        manualSql,
        contains('expected::bigint > $cloudSyncMaxExpectedVersion'),
      );
      expect(settingsSql, contains('not between 1 and $cloudSyncPushLimit'));
      expect(
        settingsSql,
        contains('expected::bigint > $cloudSyncMaxExpectedVersion'),
      );
      expect(settingsSql, contains('pin_count <> $cloudSettingsPinShardCount'));
    },
  );

  test(
    'clock injection and HTML entity decoding have a single canonical path',
    () {
      final clockBypassPattern = RegExp(r'\bDateTime\.now\s*\(\s*\)');
      final clockLeaks = <String>[];
      final clockGuardedFiles = <String, File>{
        for (final rel in [
          'src/bootstrap/journal_bootstrap.dart',
          'src/local/local_assignment_repository.dart',
        ])
          'local_app/$rel': File('${libDir.path}/$rel'),
        if (Directory('${libDir.path}/src/domain').existsSync())
          for (final file
              in Directory('${libDir.path}/src/domain')
                  .listSync(recursive: true)
                  .whereType<File>()
                  .where((f) => f.path.endsWith('.dart')))
            'local_app/${normalizeRel(file, libDir)}': file,
        for (final rel in [
          'src/chaoxing_local_client.dart',
          'src/chaoxing_coursework_client.dart',
          'src/chaoxing_exam_client.dart',
          'src/chaoxing_session_client.dart',
          'src/chaoxing_transport_client.dart',
        ])
          'chaoxing_client/$rel': File(
            '${purePackageDirs['chaoxing_client']!.path}/lib/$rel',
          ),
      };
      for (final entry in clockGuardedFiles.entries) {
        expect(
          entry.value.existsSync(),
          isTrue,
          reason: 'Missing ${entry.key}',
        );
        if (clockBypassPattern.hasMatch(entry.value.readAsStringSync())) {
          clockLeaks.add(entry.key);
        }
      }
      expect(
        clockLeaks,
        isEmpty,
        reason: 'Use injected _clock() instead of raw DateTime.now()',
      );

      final entityDecoderBody = RegExp(r'String\.fromCharCode\s*\(\s*code');
      final entityDuplicates = <String>[];
      for (final entry in workspaceLibDirs.entries) {
        for (final file
            in entry.value
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))) {
          final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
          if (rel == 'journal_core/src/text/chaoxing_html_text.dart') continue;
          if (entityDecoderBody.hasMatch(file.readAsStringSync())) {
            entityDuplicates.add(rel);
          }
        }
      }
      expect(
        entityDuplicates,
        isEmpty,
        reason:
            'Use ChaoxingHtmlText.decodeEntities instead of custom decoders',
      );
    },
  );

  test(
    'test/ raw DateTime.now() usage stays strictly within legacy ratchet allowlist (LS-001)',
    () {
      final stripRe = RegExp(
        r"r?'''[\s\S]*?'''|"
        r'r?"""[\s\S]*?"""|'
        r"r?'(?:\\.|[^'\\\n])*'|"
        r'r?"(?:\\.|[^"\\\n])*"|'
        r'//[^\n]*|'
        r'/\*[\s\S]*?\*/',
      );
      final rawNowRe = RegExp(r'\bDateTime\.now\s*\(\s*\)');
      int countRawNow(String source) {
        final code = source.replaceAllMapped(
          stripRe,
          (m) => m.group(0)!.startsWith('//') || m.group(0)!.startsWith('/*')
              ? ''
              : '""',
        );
        return rawNowRe.allMatches(code).length;
      }

      // Self-check: comments/strings are ignored; real calls are counted.
      expect(
        countRawNow(
          '// DateTime.now()\n'
          "const msg = 'DateTime.now()';\n"
          'final now = DateTime.now();\n',
        ),
        1,
      );

      // Non-increasing per-file ratchet baseline (34 files, 72 calls total).
      // New tests MUST use fixed DateTime.utc(...) or injected clock callbacks.
      const allowedRawNowByFile = <String, int>{
        'features/assignment_detail_refinement_test.dart': 1,
        'features/assignment_return_check_test.dart': 1,
        'features/display_preferences_regression_test.dart': 1,
        'features/display_preferences_test.dart': 1,
        'features/experience_ui_test.dart': 3,
        'features/home_course_labels_test.dart': 3,
        'features/home_filter_accessibility_test.dart': 2,
        'features/home_filter_persistence_test.dart': 3,
        'features/home_product_states_test.dart': 1,
        'features/home_redesign_test.dart': 2,
        'features/journal_flow_test.dart': 2,
        'features/journal_home_simplification_test.dart': 3,
        'features/journal_secondary_pages_test.dart': 1,
        'features/journal_ui_theme_pilot_test.dart': 4,
        'features/manual_entry_detail_screen_test.dart': 1,
        'features/profile_pages_test.dart': 1,
        'features/profile_screen_test.dart': 1,
        'features/reminder_history_screen_test.dart': 1,
        'features/sync_status_screen_test.dart': 1,
        'features/ui_evidence_test.dart': 1,
        'features/ui_redesign_evidence_test.dart': 1,
        'platform/background_reminder_gateway_test.dart': 5,
        'platform/manual_attachment_service_test.dart': 1,
        'services/app_update_resource_limits_test.dart': 1,
        'services/assignment_store_login_test.dart': 12,
        'services/assignment_store_sync_test.dart': 2,
        'services/assignment_store_visibility_test.dart': 2,
        'services/deadline_hydration_test.dart': 3,
        'services/fanyav3_pagination_preview_test.dart': 2,
        'services/reliability_recovery_test.dart': 2,
        'services/sync_reliability_diagnostics_test.dart': 1,
        'support/fake_journal_scope_course_catalog.dart': 1,
        'support/fake_journal_scope_home.dart': 4,
        'support/golden_font_loader.dart': 1,
      };

      final regressions = <String>[];
      var total = 0;
      for (final file
          in testDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = normalizeRel(file, testDir);
        final actual = countRawNow(file.readAsStringSync());
        total += actual;
        final allowed = allowedRawNowByFile[rel] ?? 0;
        if (actual > allowed) {
          regressions.add('$rel: actual=$actual > allowed=$allowed');
        }
      }
      expect(
        regressions,
        isEmpty,
        reason:
            'New raw DateTime.now() calls in test/ are forbidden (LS-001); '
            'use fixed DateTime.utc(...) or injected clock callbacks:\n'
            '${regressions.join('\n')}',
      );
      expect(
        total,
        lessThanOrEqualTo(72),
        reason: 'Total raw DateTime.now() calls in test/ must not increase',
      );
    },
  );

  test(
    'AndroidManifest keeps app label and forbids battery whitelist permission',
    () {
      final manifest = File(
        '${appRoot.path}/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, isNot(contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS')));
      expect(manifest, contains('android:label="学习通课业手记"'));
    },
  );

  test('fromEnvironment is centralized exclusively in BuildEnvConfig', () {
    final rawEnvPattern = RegExp(r'\bfromEnvironment\s*\(');
    final rawEnvLeaks = <String>[];
    for (final entry in workspaceLibDirs.entries) {
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        if (rel == 'journal_core/src/config/build_env_config.dart') continue;
        if (rawEnvPattern.hasMatch(file.readAsStringSync())) {
          rawEnvLeaks.add(rel);
        }
      }
    }
    expect(
      rawEnvLeaks,
      isEmpty,
      reason:
          'All compile-time fromEnvironment switches must live in BuildEnvConfig',
    );
  });

  test(
    'test/ forbids test-to-test imports and snapshot-named filenames across workspace',
    () {
      final workspaceTestDirs = <String, Directory>{
        'local_app': testDir,
        for (final entry in purePackageDirs.entries)
          entry.key: Directory('${entry.value.path}/test'),
      };
      final testToTestImport = RegExp(
        r'''^\s*(?:import|export)\s+['"](?!package:flutter_test/)([^'"]+_test\.dart)['"]''',
        multiLine: true,
      );
      final testImporters = <String>[];
      final snapshotPattern = RegExp(
        r'(?:^v\d|^batch\d|^pr\d|^phase\d|^aud\d|^nov_|_nov_|_v\d{2,}|_pilot_v\d|_\d{3,4}_test\.dart$|^review_.*remediation)',
      );
      final snapshotFiles = <String>[];

      for (final entry in workspaceTestDirs.entries) {
        final pkgName = entry.key;
        final dir = entry.value;
        if (!dir.existsSync()) continue;
        for (final file
            in dir
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))) {
          final rel = '$pkgName/${normalizeRel(file, dir)}';
          for (final match in testToTestImport.allMatches(
            file.readAsStringSync(),
          )) {
            testImporters.add('$rel -> ${match.group(1)}');
          }
          final name = file.uri.pathSegments.last;
          if (name.endsWith('_test.dart') && snapshotPattern.hasMatch(name)) {
            snapshotFiles.add(rel);
          }
        }
      }
      expect(
        testImporters,
        isEmpty,
        reason:
            'Executable *_test.dart files must not import other *_test.dart files; '
            'extract shared fixtures into test/support/.',
      );
      snapshotFiles.sort();
      expect(
        snapshotFiles,
        isEmpty,
        reason:
            'Name test files after the domain/module under test rather than '
            'version, batch, phase, month, remediation, or PR snapshots.',
      );
    },
  );

  test('contract raw-seeding harness is restricted to legacy contract layer and '
      'behavioral suite contains zero raw storage keys', () {
    const harnessImportPattern = 'shared_prefs_contract_harness.dart';
    final rawChannelSymbols = RegExp(
      r'\b(?:LegacyPrefsContractFixture|ContractSharedPreferencesStore)\b',
    );
    final allowedRawChannelFiles = <String>{
      'local_app/test/support/shared_prefs_contract_harness.dart',
      'local_app/test/local/legacy_prefs_format_contract_test.dart',
      'local_app/test/guards/architecture_guard_test.dart',
    };
    final allowedHarnessImportFiles = <String>{
      ...allowedRawChannelFiles,
      'local_app/test/local/repository_behavior_contract_test.dart',
    };

    final scanRoots = <String, Directory>{
      'local_app/lib': libDir,
      'local_app/test': testDir,
      for (final entry in purePackageDirs.entries) ...<String, Directory>{
        '${entry.key}/lib': Directory('${entry.value.path}/lib'),
        '${entry.key}/test': Directory('${entry.value.path}/test'),
      },
    };
    final rawChannelViolations = <String>[];
    final harnessImportViolations = <String>[];
    for (final entry in scanRoots.entries) {
      if (!entry.value.existsSync()) continue;
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((File f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        final text = file.readAsStringSync();
        if (!allowedRawChannelFiles.contains(rel) &&
            rawChannelSymbols.hasMatch(text)) {
          rawChannelViolations.add(rel);
        }
        if (!allowedHarnessImportFiles.contains(rel) &&
            text.contains(harnessImportPattern)) {
          harnessImportViolations.add(rel);
        }
      }
    }
    expect(
      rawChannelViolations,
      isEmpty,
      reason:
          'LegacyPrefsContractFixture / ContractSharedPreferencesStore must '
          'only be used in shared_prefs_contract_harness.dart and '
          'legacy_prefs_format_contract_test.dart so business/UI tests '
          'cannot bypass setMockInitialValues/seedRaw ratchets.',
    );
    expect(
      harnessImportViolations,
      isEmpty,
      reason:
          'shared_prefs_contract_harness.dart is restricted to the P2.3 '
          'contract test entrypoints.',
    );

    final lists = LocalAssignmentRepository.storageKeyListsForTest;
    final forbiddenRawKeys = <String>{
      ...lists.scopedKeys,
      ...lists.notebookCheckpointKeys,
      ...lists.settingsCheckpointKeys,
      ...lists.publicationKeys,
      ...lists.accountReloadKeys,
      'journal_account_owner',
      'journal_account_switch',
      'journal_account_archive_',
      'journal_account_unverified_active_',
      'journal_account_unverified_history_',
      'journal_account_switch_recovery_owner',
      'journal_account_switch_recovery_state_v1',
      'notification_schedule_v2_journal_',
      'notification_schedule_v2_active_',
      'notification_summary_evidence_v1',
      'local_assignments',
      'local_hidden_completed_assignment_ids',
    };
    final stringLiteralPattern = RegExp(
      r"""r?(?:'''[\s\S]*?'''|\"\"\"[\s\S]*?\"\"\"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\")""",
    );
    final behaviorFiles = <String, File>{
      'journal_data/lib/src/testing/repository_contract_suite.dart': File(
        '${purePackageDirs['journal_data']!.path}/lib/src/testing/repository_contract_suite.dart',
      ),
      'local_app/test/local/repository_behavior_contract_test.dart': File(
        '${testDir.path}/local/repository_behavior_contract_test.dart',
      ),
    };
    final rawKeyLeaks = <String>[];
    for (final entry in behaviorFiles.entries) {
      expect(entry.value.existsSync(), isTrue, reason: entry.key);
      final text = entry.value.readAsStringSync();
      for (final match in stringLiteralPattern.allMatches(text)) {
        final literal = match.group(0)!;
        for (final key in forbiddenRawKeys) {
          if (literal.contains(key)) {
            rawKeyLeaks.add('${entry.key}: literal $literal contains $key');
          }
        }
      }
    }
    expect(
      rawKeyLeaks,
      isEmpty,
      reason:
          'Behavioral contract layer must never reference raw physical '
          'storage keys (13.1 #2).',
    );
  });

  // 物理键字面量与 SharedPreferences 调用键来源守卫（已知限制见文件头注释）。
  test('StorageKeyRegistry owns all physical storage key literals and '
      'shared_preferences stays scoped to local storage layer (P2.6)', () {
    final registeredKeys = StorageKeyRegistry.allRegisteredKeysAndPrefixes;
    final dynamicPrefixes = <String>[
      for (final spec in StorageKeyRegistry.allSpecs)
        if (spec.valueKind == StorageValueKind.dynamicMapPrefix) spec.key,
    ];
    expect(registeredKeys.length, greaterThanOrEqualTo(80));
    expect(dynamicPrefixes, hasLength(5));
    final dynamicPrefixSet = dynamicPrefixes.toSet();

    final registrySourceFile = File(
      '${purePackageDirs['journal_data']!.path}/lib/src/registry/storage_key_registry.dart',
    );
    expect(registrySourceFile.existsSync(), isTrue);
    final registrySource = registrySourceFile.readAsStringSync();
    final dynamicPrefixRegistryExprs = <String>{};
    final fixedKeyRegistryExprs = <String>{};
    for (final m in RegExp(
      r"static\s+const\s+String\s+([A-Za-z_]\w*)\s*=\s*'([^']+)';",
    ).allMatches(registrySource)) {
      final member = m.group(1)!;
      final val = m.group(2)!;
      if (dynamicPrefixSet.contains(val)) {
        dynamicPrefixRegistryExprs.add('StorageKeyRegistry.$member');
      } else if (registeredKeys.contains(val)) {
        fixedKeyRegistryExprs.add('StorageKeyRegistry.$member');
      }
    }
    expect(dynamicPrefixRegistryExprs, hasLength(5));
    expect(fixedKeyRegistryExprs.length, greaterThanOrEqualTo(50));

    const registryCollectionExprs = <String>{
      'StorageKeyRegistry.scopedKeys',
      'StorageKeyRegistry.notebookCheckpointKeys',
      'StorageKeyRegistry.settingsCheckpointKeys',
      'StorageKeyRegistry.publicationKeys',
      'StorageKeyRegistry.accountReloadKeys',
      'StorageKeyRegistry.retiredAccountScopedKeys',
      'StorageKeyRegistry.allRegisteredKeysAndPrefixes',
    };

    ({
      String codeWithoutComments,
      String codeWithoutCommentsOrStrings,
      List<({int line, String text})> stringSegments,
      List<({int offset, int line, String expr})> interpolations,
    })
    lexDartSource(String source) {
      final noComments = StringBuffer();
      final noStrings = StringBuffer();
      final segments = <({int line, String text})>[];
      final interpolations = <({int offset, int line, String expr})>[];
      var i = 0;
      var line = 1;
      final n = source.length;

      String decodeEscape(int start, void Function(int next) setNext) {
        if (start >= n) {
          setNext(start);
          return '';
        }
        final ch = source[start];
        switch (ch) {
          case 'n':
            setNext(start + 1);
            return '\n';
          case 'r':
            setNext(start + 1);
            return '\r';
          case 't':
            setNext(start + 1);
            return '\t';
          case 'b':
            setNext(start + 1);
            return '\b';
          case 'f':
            setNext(start + 1);
            return '\f';
          case 'v':
            setNext(start + 1);
            return '\v';
          case 'x':
            if (start + 3 <= n) {
              final hex = int.tryParse(
                source.substring(start + 1, start + 3),
                radix: 16,
              );
              if (hex != null) {
                setNext(start + 3);
                return String.fromCharCode(hex);
              }
            }
            setNext(start + 1);
            return ch;
          case 'u':
            if (start + 1 < n && source[start + 1] == '{') {
              final close = source.indexOf('}', start + 2);
              if (close != -1) {
                final hex = int.tryParse(
                  source.substring(start + 2, close),
                  radix: 16,
                );
                if (hex != null) {
                  setNext(close + 1);
                  return String.fromCharCode(hex);
                }
              }
            } else if (start + 5 <= n) {
              final hex = int.tryParse(
                source.substring(start + 1, start + 5),
                radix: 16,
              );
              if (hex != null) {
                setNext(start + 5);
                return String.fromCharCode(hex);
              }
            }
            setNext(start + 1);
            return ch;
          default:
            if (ch == '\n') line++;
            setNext(start + 1);
            return ch;
        }
      }

      ({int pos, int line, bool isRaw, String quote, String betweenNoComments})?
      peekConcatenatedString(int fromPos, int fromLine) {
        var j = fromPos;
        var jLine = fromLine;
        var sawPlus = false;
        final between = StringBuffer();
        while (j < n) {
          final ch = source[j];
          if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
            if (ch == '\n') jLine++;
            between.write(ch);
            j++;
            continue;
          }
          if (source.startsWith('//', j)) {
            j += 2;
            while (j < n && source[j] != '\n') {
              j++;
            }
            continue;
          }
          if (source.startsWith('/*', j)) {
            j += 2;
            while (j < n && !source.startsWith('*/', j)) {
              if (source[j] == '\n') {
                jLine++;
                between.write('\n');
              }
              j++;
            }
            if (j < n) j += 2;
            between.write(' ');
            continue;
          }
          if (!sawPlus &&
              ch == '+' &&
              (j + 1 >= n || (source[j + 1] != '+' && source[j + 1] != '='))) {
            sawPlus = true;
            between.write('+');
            j++;
            continue;
          }
          break;
        }
        if (j >= n) return null;
        var nextIsRaw = false;
        var k = j;
        if ((source[k] == 'r' || source[k] == 'R') &&
            k + 1 < n &&
            (source[k + 1] == '\'' || source[k + 1] == '"')) {
          nextIsRaw = true;
          k++;
        }
        String? nextQuote;
        if (source.startsWith("'''", k)) {
          nextQuote = "'''";
        } else if (source.startsWith('"""', k)) {
          nextQuote = '"""';
        } else if (source[k] == '\'') {
          nextQuote = '\'';
        } else if (source[k] == '"') {
          nextQuote = '"';
        }
        if (nextQuote == null) return null;
        return (
          pos: k + nextQuote.length,
          line: jLine,
          isRaw: nextIsRaw,
          quote: nextQuote,
          betweenNoComments: between.toString(),
        );
      }

      void writeMaskedStringChars(String s) {
        for (var idx = 0; idx < s.length; idx++) {
          noStrings.write(s[idx] == '\n' ? '\n' : ' ');
        }
      }

      void parseDart({required bool untilClosingBrace}) {
        var braceDepth = 0;
        while (i < n) {
          if (source.startsWith('//', i)) {
            i += 2;
            while (i < n && source[i] != '\n') {
              i++;
            }
            continue;
          }
          if (source.startsWith('/*', i)) {
            i += 2;
            while (i < n && !source.startsWith('*/', i)) {
              if (source[i] == '\n') {
                line++;
                noComments.write('\n');
                noStrings.write('\n');
              }
              i++;
            }
            if (i < n) i += 2;
            noComments.write(' ');
            noStrings.write(' ');
            continue;
          }

          var isRaw = false;
          String? quote;
          if ((source[i] == 'r' || source[i] == 'R') &&
              i + 1 < n &&
              (source[i + 1] == '\'' || source[i + 1] == '"')) {
            isRaw = true;
            i++;
          }
          if (source.startsWith("'''", i)) {
            quote = "'''";
          } else if (source.startsWith('"""', i)) {
            quote = '"""';
          } else if (source[i] == '\'') {
            quote = '\'';
          } else if (source[i] == '"') {
            quote = '"';
          }

          if (quote != null) {
            var activeQuote = quote;
            var activeRaw = isRaw;
            final startLine = line;
            var multiline = activeQuote.length == 3;
            if (activeRaw) {
              noComments.write('r');
              noStrings.write(' ');
            }
            noComments.write(activeQuote);
            noStrings.write('"${' ' * (activeQuote.length - 1)}');
            i += activeQuote.length;
            final seg = StringBuffer();
            while (true) {
              while (i < n) {
                if (source.startsWith(activeQuote, i)) {
                  noComments.write(activeQuote);
                  noStrings.write('${' ' * (activeQuote.length - 1)}"');
                  i += activeQuote.length;
                  break;
                }
                final ch = source[i];
                if (!multiline && ch == '\n') {
                  break;
                }
                if (!activeRaw && ch == '\\') {
                  noComments.write('\\');
                  noStrings.write(' ');
                  var nextIdx = i + 1;
                  final decoded = decodeEscape(i + 1, (nxt) => nextIdx = nxt);
                  if (nextIdx <= n) {
                    final escSlice = source.substring(i + 1, nextIdx);
                    noComments.write(escSlice);
                    writeMaskedStringChars(escSlice);
                  }
                  seg.write(decoded);
                  i = nextIdx;
                  continue;
                }
                if (!activeRaw && ch == '\$' && i + 1 < n) {
                  final nextCh = source[i + 1];
                  if (nextCh == '{') {
                    segments.add((line: startLine, text: seg.toString()));
                    seg.clear();
                    final interpOffset = noComments.length;
                    final interpLine = line;
                    noComments.write('\${');
                    noStrings.write('" ');
                    i += 2;
                    final exprStartInNoComments = noComments.length;
                    parseDart(untilClosingBrace: true);
                    final exprText = noComments.toString().substring(
                      exprStartInNoComments,
                    );
                    interpolations.add((
                      offset: interpOffset,
                      line: interpLine,
                      expr: exprText,
                    ));
                    noComments.write('}');
                    noStrings.write('"');
                    continue;
                  } else if (RegExp(r'[A-Za-z_]').hasMatch(nextCh)) {
                    segments.add((line: startLine, text: seg.toString()));
                    seg.clear();
                    final interpOffset = noComments.length;
                    final interpLine = line;
                    noComments.write('\$');
                    noStrings.write(' ');
                    i++;
                    final idBuf = StringBuffer();
                    while (i < n &&
                        RegExp(r'[A-Za-z0-9_]').hasMatch(source[i])) {
                      noComments.write(source[i]);
                      noStrings.write(source[i]);
                      idBuf.write(source[i]);
                      i++;
                    }
                    interpolations.add((
                      offset: interpOffset,
                      line: interpLine,
                      expr: idBuf.toString(),
                    ));
                    continue;
                  }
                }
                if (ch == '\n') {
                  line++;
                  noStrings.write('\n');
                } else {
                  noStrings.write(' ');
                }
                noComments.write(ch);
                seg.write(ch);
                i++;
              }
              final chained = peekConcatenatedString(i, line);
              if (chained == null) {
                break;
              }
              noComments.write(chained.betweenNoComments);
              writeMaskedStringChars(chained.betweenNoComments);
              if (chained.isRaw) {
                noComments.write('r');
                noStrings.write(' ');
              }
              noComments.write(chained.quote);
              writeMaskedStringChars(chained.quote);
              i = chained.pos;
              line = chained.line;
              activeRaw = chained.isRaw;
              activeQuote = chained.quote;
              multiline = activeQuote.length == 3;
            }
            segments.add((line: startLine, text: seg.toString()));
            continue;
          }

          final ch = source[i];
          if (ch == '\n') line++;
          if (untilClosingBrace) {
            if (ch == '{') {
              braceDepth++;
            } else if (ch == '}') {
              if (braceDepth == 0) {
                i++;
                return;
              }
              braceDepth--;
            }
          }
          noComments.write(ch);
          noStrings.write(ch);
          i++;
        }
      }

      parseDart(untilClosingBrace: false);
      final outNoComments = noComments.toString();
      final outNoStrings = noStrings.toString();
      expect(outNoComments.length, equals(outNoStrings.length));
      return (
        codeWithoutComments: outNoComments,
        codeWithoutCommentsOrStrings: outNoStrings,
        stringSegments: segments,
        interpolations: interpolations,
      );
    }

    List<String> splitTopLevelCallArgs(String argsSource) {
      final result = <String>[];
      final current = StringBuffer();
      var paren = 0;
      var bracket = 0;
      var brace = 0;
      var i = 0;
      final n = argsSource.length;
      while (i < n) {
        final ch = argsSource[i];
        if (ch == '\'' || ch == '"') {
          String quote = ch;
          if (argsSource.startsWith("'''", i)) {
            quote = "'''";
          } else if (argsSource.startsWith('"""', i)) {
            quote = '"""';
          }
          current.write(quote);
          i += quote.length;
          while (i < n) {
            if (argsSource.startsWith(quote, i)) {
              current.write(quote);
              i += quote.length;
              break;
            }
            if (argsSource[i] == '\\' && i + 1 < n) {
              current.write(argsSource[i]);
              current.write(argsSource[i + 1]);
              i += 2;
              continue;
            }
            current.write(argsSource[i]);
            i++;
          }
          continue;
        }
        if (ch == '(') {
          paren++;
        } else if (ch == ')') {
          if (paren > 0) paren--;
        } else if (ch == '[') {
          bracket++;
        } else if (ch == ']') {
          if (bracket > 0) bracket--;
        } else if (ch == '{') {
          brace++;
        } else if (ch == '}') {
          if (brace > 0) brace--;
        } else if (ch == ',' && paren == 0 && bracket == 0 && brace == 0) {
          result.add(current.toString().trim());
          current.clear();
          i++;
          continue;
        }
        current.write(ch);
        i++;
      }
      final tail = current.toString().trim();
      if (tail.isNotEmpty) {
        result.add(tail);
      }
      return result;
    }

    String? extractBalancedDelimited(
      String text,
      int openIndex,
      String openCh,
      String closeCh,
    ) {
      if (openIndex < 0 ||
          openIndex >= text.length ||
          text[openIndex] != openCh) {
        return null;
      }
      var depth = 0;
      var i = openIndex;
      final n = text.length;
      while (i < n) {
        final ch = text[i];
        if (ch == '\'' || ch == '"') {
          String quote = ch;
          if (text.startsWith("'''", i)) {
            quote = "'''";
          } else if (text.startsWith('"""', i)) {
            quote = '"""';
          }
          i += quote.length;
          while (i < n) {
            if (text.startsWith(quote, i)) {
              i += quote.length;
              break;
            }
            if (text[i] == '\\' && i + 1 < n) {
              i += 2;
              continue;
            }
            i++;
          }
          continue;
        }
        if (ch == openCh) {
          depth++;
        } else if (ch == closeCh) {
          depth--;
          if (depth == 0) {
            return text.substring(openIndex + 1, i);
          }
        }
        i++;
      }
      return null;
    }

    String? extractBalancedCallArgs(String text, int openParenIndex) =>
        extractBalancedDelimited(text, openParenIndex, '(', ')');

    int findTopLevelSemicolon(String text, int startIndex) {
      var paren = 0;
      var bracket = 0;
      var brace = 0;
      var i = startIndex;
      final n = text.length;
      while (i < n) {
        final ch = text[i];
        if (ch == '\'' || ch == '"') {
          String quote = ch;
          if (text.startsWith("'''", i)) {
            quote = "'''";
          } else if (text.startsWith('"""', i)) {
            quote = '"""';
          }
          i += quote.length;
          while (i < n) {
            if (text.startsWith(quote, i)) {
              i += quote.length;
              break;
            }
            if (text[i] == '\\' && i + 1 < n) {
              i += 2;
              continue;
            }
            i++;
          }
          continue;
        }
        if (ch == '(') {
          paren++;
        } else if (ch == ')') {
          if (paren > 0) paren--;
        } else if (ch == '[') {
          bracket++;
        } else if (ch == ']') {
          if (bracket > 0) bracket--;
        } else if (ch == '{') {
          brace++;
        } else if (ch == '}') {
          if (brace > 0) brace--;
        } else if (ch == ';' && paren == 0 && bracket == 0 && brace == 0) {
          return i;
        }
        i++;
      }
      return -1;
    }

    int lineOfOffset(String text, int offset) {
      var line = 1;
      for (var i = 0; i < offset && i < text.length; i++) {
        if (text[i] == '\n') line++;
      }
      return line;
    }

    List<String> detectStorageCallKeyViolations(
      String relPath,
      String codeWithoutComments,
      String codeWithoutCommentsOrStrings,
      List<({int offset, int line, String expr})> interpolations,
    ) {
      final violations = <String>[];

      String unwrapParens(String rawExpr) {
        var expr = rawExpr.trim();
        while (expr.startsWith('(') && expr.endsWith(')')) {
          final inner = extractBalancedCallArgs(expr, 0);
          if (inner != null && inner.length == expr.length - 2) {
            expr = inner.trim();
          } else {
            break;
          }
        }
        return expr;
      }

      // 1) Identify SharedPreferences-typed variables, callback handles & aliases.
      final prefsVars = <String>{};
      for (final m in RegExp(
        r'\bSharedPreferences\??\s+([A-Za-z_]\w*)\b',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'\b([A-Za-z_]\w*)\s*=\s*(?:[A-Za-z_]\w*\s*\?\?\s*)?await\s+SharedPreferences\.getInstance\s*\(',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'SharedPreferences\.getInstance\s*\(\s*\)\s*\.then\s*\(\s*\(\s*(?:SharedPreferences\??\s+)?([A-Za-z_]\w*)\s*\)',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'\b_?runScoped(?:Write|Read)(?:<[^>]+>)?\s*\((?:[^()]*,\s*)?\(\s*(?:SharedPreferences\??\s+)?([A-Za-z_]\w*)\s*\)',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      var prefsAliasChanged = true;
      while (prefsAliasChanged) {
        prefsAliasChanged = false;
        for (final m in RegExp(
          r'\b(?:const|final|var|SharedPreferences\??)\s+([A-Za-z_]\w*)\s*=\s*\(?\s*([A-Za-z_]\w*)\s*!?\s*\)?\s*;',
        ).allMatches(codeWithoutComments)) {
          final lhs = m.group(1)!;
          final rhs = m.group(2)!;
          if (prefsVars.contains(rhs) && prefsVars.add(lhs)) {
            prefsAliasChanged = true;
          }
        }
      }

      const externalFixedKeyAliases = <String>{
        'LocalAssignmentRepository.allowUrgentNightBreakthroughKey',
        'LocalAssignmentRepository.deadlineNotificationChannelKey',
        'LocalAssignmentRepository.deadlineChannelV2AutoMigratedKey',
        'LocalAssignmentRepository.deadlineChannelV3AutoMigratedKey',
        'AssignmentChangeLog.key',
      };

      bool evalDynamicPrefixExpr(
        String rawExpr,
        Set<String> activeDynamicPrefixIds,
      ) {
        final expr = unwrapParens(rawExpr);
        if (expr.isEmpty) return false;
        return dynamicPrefixRegistryExprs.contains(expr) ||
            activeDynamicPrefixIds.contains(expr);
      }

      bool evalRegistryKeyExpr(
        String rawExpr,
        Set<String> activeKeyIds,
        Set<String> activeDynamicPrefixIds,
        Set<String> activeFns,
      ) {
        final expr = unwrapParens(rawExpr);
        if (expr.isEmpty) return false;
        if (externalFixedKeyAliases.contains(expr) ||
            fixedKeyRegistryExprs.contains(expr)) {
          return true;
        }
        final registryCall = RegExp(
          r'^StorageKeyRegistry\.(singleRecoveryBackupOf|historyRecoveryBackupsOf)\s*\(([\s\S]+)\)$',
        ).firstMatch(expr);
        if (registryCall != null) {
          final innerArg = registryCall
              .group(2)!
              .trim()
              .replaceFirst(RegExp(r',\s*$'), '');
          return evalRegistryKeyExpr(
            innerArg,
            activeKeyIds,
            activeDynamicPrefixIds,
            activeFns,
          );
        }
        if (activeKeyIds.contains(expr)) return true;
        final fnCall = RegExp(
          r'^([A-Za-z_]\w*)\s*\(([\s\S]*)\)$',
        ).firstMatch(expr);
        if (fnCall != null && activeFns.contains(fnCall.group(1)!)) {
          return true;
        }
        if ((expr.startsWith('\'') && expr.endsWith('\'')) ||
            (expr.startsWith('"') && expr.endsWith('"'))) {
          final quote = expr[0];
          if (expr.length < 2 || expr.startsWith('$quote$quote$quote')) {
            return false;
          }
          final body = expr.substring(1, expr.length - 1);
          // Only the 4 registered dynamic prefixes (or their aliases) may form
          // interpolated keys, and ONLY with a pure suffix interpolation and
          // zero extra literal characters anywhere.
          final interp = RegExp(
            r'^(?:\$([A-Za-z_]\w*)|\$\{\s*(StorageKeyRegistry\.[A-Za-z_]\w*|[A-Za-z_]\w*)\s*\})(?:\$([A-Za-z_]\w*)|\$\{([^{}'
            '\'"'
            r']+)\})$',
          ).firstMatch(body);
          if (interp != null) {
            final prefixRef = (interp.group(1) ?? interp.group(2)!).trim();
            final suffixRef = (interp.group(3) ?? interp.group(4)!).trim();
            return suffixRef.isNotEmpty &&
                evalDynamicPrefixExpr(prefixRef, activeDynamicPrefixIds);
          }
          return false;
        }
        return false;
      }

      bool evalRegistryCollectionExpr(
        String rawExpr,
        Set<String> activeKeyIds,
        Set<String> activeDynamicPrefixIds,
        Set<String> activeCollections,
        Set<String> activeFns,
      ) {
        final expr = unwrapParens(rawExpr);
        if (expr.isEmpty) return false;
        if (registryCollectionExprs.contains(expr)) return true;
        if (activeCollections.contains(expr)) return true;
        if ((expr.startsWith('[') && expr.endsWith(']')) ||
            (expr.startsWith('{') && expr.endsWith('}'))) {
          var inner = expr.substring(1, expr.length - 1).trim();
          if (inner.isEmpty) return false;
          final elems = splitTopLevelCallArgs(inner);
          if (elems.isEmpty) return false;
          bool checkElem(String rawElem) {
            var elem = rawElem.trim();
            if (elem.isEmpty) return true;
            if (elem.startsWith('if')) {
              final afterIf = elem.substring(2).trimLeft();
              if (afterIf.startsWith('(')) {
                final cond = extractBalancedCallArgs(afterIf, 0);
                if (cond != null) {
                  elem = afterIf.substring(cond.length + 2).trim();
                }
              }
            }
            if (elem.startsWith('...?')) {
              return evalRegistryCollectionExpr(
                elem.substring(4),
                activeKeyIds,
                activeDynamicPrefixIds,
                activeCollections,
                activeFns,
              );
            }
            if (elem.startsWith('...')) {
              return evalRegistryCollectionExpr(
                elem.substring(3),
                activeKeyIds,
                activeDynamicPrefixIds,
                activeCollections,
                activeFns,
              );
            }
            return evalRegistryKeyExpr(
              elem,
              activeKeyIds,
              activeDynamicPrefixIds,
              activeFns,
            );
          }

          return elems.every(checkElem);
        }
        final getKeysWhere = RegExp(
          r'^([A-Za-z_]\w*)\.getKeys\s*\(\s*\)\s*\.where\s*\(([\s\S]+)\)$',
        ).firstMatch(expr);
        if (getKeysWhere != null && prefsVars.contains(getKeysWhere.group(1))) {
          final pred = getKeysWhere.group(2)!;
          final startsWithMatches = RegExp(
            r'\.startsWith\s*\(([^)]+)\)',
          ).allMatches(pred).toList();
          return startsWithMatches.isNotEmpty &&
              startsWithMatches.every(
                (m) =>
                    evalDynamicPrefixExpr(m.group(1)!, activeDynamicPrefixIds),
              );
        }
        if (expr.contains('?') && expr.contains(':')) {
          final q = expr.indexOf('?');
          final c = expr.lastIndexOf(':');
          if (q < c) {
            final left = expr.substring(q + 1, c).trim();
            final right = expr.substring(c + 1).trim();
            return (left == 'raw.keys' ||
                    evalRegistryCollectionExpr(
                      left,
                      activeKeyIds,
                      activeDynamicPrefixIds,
                      activeCollections,
                      activeFns,
                    )) &&
                (right == 'raw.keys' ||
                    evalRegistryCollectionExpr(
                      right,
                      activeKeyIds,
                      activeDynamicPrefixIds,
                      activeCollections,
                      activeFns,
                    ));
          }
        }
        if (RegExp(r'^[A-Za-z_]\w*\.(?:where|take|skip)\s*\(').hasMatch(expr)) {
          final recv = expr.split('.').first.trim();
          return evalRegistryCollectionExpr(
            recv,
            activeKeyIds,
            activeDynamicPrefixIds,
            activeCollections,
            activeFns,
          );
        }
        return false;
      }

      // 2) Discover all function/method scopes (handles nullable/generic/record
      //    return types and full balanced `=> ...;` arrow bodies).
      const excludedFnKeywords = <String>{
        'if',
        'for',
        'while',
        'switch',
        'catch',
        'return',
        'await',
        'throw',
        'new',
        'const',
        'assert',
        'super',
        'case',
      };
      const invalidPrecedingWords = <String>{
        'return',
        'await',
        'throw',
        'case',
        'new',
        'const',
        'else',
        'in',
        'is',
        'as',
        'yield',
      };
      final rawFnScopes =
          <
            ({
              String name,
              int declOffset,
              int bodyOffset,
              int bodyEnd,
              String body,
              String rawParams,
            })
          >[];
      final declCallOffsets = <int>{};
      for (final m in RegExp(
        r'(?<![.\w])([A-Za-z_]\w*)\s*(?:<(?:[^<>{};()]|<[^<>{};()]*>)*>\s*)?\(',
      ).allMatches(codeWithoutComments)) {
        final fnName = m.group(1)!;
        if (excludedFnKeywords.contains(fnName)) continue;
        // Require a return-type / modifier token before `fnName` so closures
        // or pattern arms like `case Foo(x) =>` do not masquerade as functions.
        var prev = m.start - 1;
        while (prev >= 0 && RegExp(r'\s').hasMatch(codeWithoutComments[prev])) {
          prev--;
        }
        if (prev < 0 ||
            !RegExp(r'[A-Za-z0-9_>?)]').hasMatch(codeWithoutComments[prev])) {
          continue;
        }
        if (RegExp(r'[A-Za-z0-9_]').hasMatch(codeWithoutComments[prev])) {
          var wordStart = prev;
          while (wordStart > 0 &&
              RegExp(
                r'[A-Za-z0-9_]',
              ).hasMatch(codeWithoutComments[wordStart - 1])) {
            wordStart--;
          }
          final prevWord = codeWithoutComments.substring(wordStart, prev + 1);
          if (invalidPrecedingWords.contains(prevWord)) continue;
        }

        final openParenIdx = m.end - 1;
        final rawParams = extractBalancedCallArgs(
          codeWithoutComments,
          openParenIdx,
        );
        if (rawParams == null) continue;
        var cursor = openParenIdx + rawParams.length + 2;
        while (cursor < codeWithoutComments.length &&
            RegExp(r'\s').hasMatch(codeWithoutComments[cursor])) {
          cursor++;
        }
        for (final asyncMod in const <String>['async*', 'async', 'sync*']) {
          if (codeWithoutComments.startsWith(asyncMod, cursor)) {
            final afterMod = cursor + asyncMod.length;
            if (afterMod >= codeWithoutComments.length ||
                !RegExp(
                  r'[A-Za-z0-9_]',
                ).hasMatch(codeWithoutComments[afterMod])) {
              cursor = afterMod;
              while (cursor < codeWithoutComments.length &&
                  RegExp(r'\s').hasMatch(codeWithoutComments[cursor])) {
                cursor++;
              }
              break;
            }
          }
        }
        String? body;
        var bodyOffset = cursor;
        var bodyEnd = cursor;
        if (cursor < codeWithoutComments.length &&
            codeWithoutComments[cursor] == '{') {
          final inner = extractBalancedDelimited(
            codeWithoutComments,
            cursor,
            '{',
            '}',
          );
          if (inner == null) continue;
          body = inner;
          bodyOffset = cursor + 1;
          bodyEnd = bodyOffset + inner.length;
        } else if (cursor < codeWithoutComments.length &&
            codeWithoutComments.startsWith('=>', cursor)) {
          final semi = findTopLevelSemicolon(codeWithoutComments, cursor + 2);
          if (semi == -1) continue;
          body = codeWithoutComments.substring(cursor + 2, semi);
          bodyOffset = cursor + 2;
          bodyEnd = semi;
        } else {
          continue;
        }
        declCallOffsets.add(m.start);
        rawFnScopes.add((
          name: fnName,
          declOffset: m.start,
          bodyOffset: bodyOffset,
          bodyEnd: bodyEnd,
          body: body,
          rawParams: rawParams,
        ));
      }

      bool isInsideAnyFnBody(int offset) => rawFnScopes.any(
        (sc) => offset >= sc.declOffset && offset <= sc.bodyEnd,
      );

      // 3) File-wide class/top-level constant & arrow-helper provenance.
      final varDeclPattern = RegExp(
        r'\b(?:static\s+)?(?:const|final|var|(?:(?:List|Set|Iterable)<String>|String))\s+(?:(?:List|Set|Iterable)<String>\s+|String\s+)?([A-Za-z_]\w*)\s*=\s*([^;]+);',
      );
      final topVarDecls = <String, List<String>>{};
      final allVarDeclsForStaticEval = <String, List<String>>{};
      for (final m in varDeclPattern.allMatches(codeWithoutComments)) {
        final id = m.group(1)!;
        final rhs = m.group(2)!.trim();
        allVarDeclsForStaticEval.putIfAbsent(id, () => <String>[]).add(rhs);
        if (!isInsideAnyFnBody(m.start)) {
          topVarDecls.putIfAbsent(id, () => <String>[]).add(rhs);
        }
      }

      final arrowFns = <String, String>{};
      for (final sc in rawFnScopes) {
        final codeStart = sc.bodyOffset - 2;
        if (codeStart >= 0 && codeWithoutComments.startsWith('=>', codeStart)) {
          arrowFns[sc.name] = sc.body.trim();
        }
      }

      final baseFixedKeyIds = <String>{};
      final baseDynamicPrefixIds = <String>{};
      final baseRegistryCollections = <String>{};
      final baseRegistryFns = <String>{};
      var baseChanged = true;
      while (baseChanged) {
        baseChanged = false;
        for (final entry in topVarDecls.entries) {
          final id = entry.key;
          if (!baseDynamicPrefixIds.contains(id) &&
              entry.value.isNotEmpty &&
              entry.value.every(
                (rhs) => evalDynamicPrefixExpr(rhs, baseDynamicPrefixIds),
              )) {
            baseDynamicPrefixIds.add(id);
            baseChanged = true;
          } else if (!baseFixedKeyIds.contains(id) &&
              !baseDynamicPrefixIds.contains(id) &&
              entry.value.isNotEmpty &&
              entry.value.every(
                (rhs) => evalRegistryKeyExpr(
                  rhs,
                  baseFixedKeyIds,
                  baseDynamicPrefixIds,
                  baseRegistryFns,
                ),
              )) {
            baseFixedKeyIds.add(id);
            baseChanged = true;
          }
          if (!baseRegistryCollections.contains(id) &&
              entry.value.isNotEmpty &&
              entry.value.every(
                (rhs) => evalRegistryCollectionExpr(
                  rhs,
                  baseFixedKeyIds,
                  baseDynamicPrefixIds,
                  baseRegistryCollections,
                  baseRegistryFns,
                ),
              )) {
            baseRegistryCollections.add(id);
            baseChanged = true;
          }
        }
        for (final entry in arrowFns.entries) {
          if (!baseRegistryFns.contains(entry.key) &&
              evalRegistryKeyExpr(
                entry.value,
                baseFixedKeyIds,
                baseDynamicPrefixIds,
                baseRegistryFns,
              )) {
            baseRegistryFns.add(entry.key);
            baseChanged = true;
          }
        }
      }

      // 4) Build enriched per-function scopes (local provenance + `for` ranges).
      final fnScopes =
          <
            ({
              String name,
              int declOffset,
              int bodyOffset,
              int bodyEnd,
              String body,
              List<({String name, bool isKeyParam})> params,
              Set<String> validKeyParams,
              Set<String> provenFixedKeyIds,
              Set<String> localOnlyProvenFixedKeyIds,
              Set<String> dynamicPrefixIds,
              Set<String> collections,
              List<({String id, int start, int end})> forKeyRanges,
            })
          >[];

      for (final raw in rawFnScopes) {
        final cleanedParams = raw.rawParams
            .replaceAll('{', '')
            .replaceAll('}', '')
            .replaceAll('[', '')
            .replaceAll(']', '');
        final parts = splitTopLevelCallArgs(cleanedParams);
        final recorded = <({String name, bool isKeyParam})>[];
        final validKeyParams = <String>{};
        final validCollectionParams = <String>{};
        for (final part in parts) {
          final eqIdx = part.indexOf('=');
          final lhs = (eqIdx == -1 ? part : part.substring(0, eqIdx)).trim();
          final defaultRhs = eqIdx == -1
              ? null
              : part.substring(eqIdx + 1).trim();
          final defaultTainted =
              defaultRhs != null &&
              !evalRegistryKeyExpr(
                defaultRhs,
                baseFixedKeyIds,
                baseDynamicPrefixIds,
                baseRegistryFns,
              );
          final strMatch = RegExp(
            r'(?:required\s+)?(?:final\s+)?String\??\s+([A-Za-z_]\w*)$',
          ).firstMatch(lhs);
          final iterMatch = RegExp(
            r'(?:required\s+)?(?:final\s+)?(?:Iterable|List|Set)<String>\s+([A-Za-z_]\w*)$',
          ).firstMatch(lhs);
          if (strMatch != null) {
            final pName = strMatch.group(1)!;
            if (!defaultTainted) {
              validKeyParams.add(pName);
            }
            recorded.add((name: pName, isKeyParam: true));
          } else if (iterMatch != null) {
            final pName = iterMatch.group(1)!;
            if (!defaultTainted) {
              validCollectionParams.add(pName);
            }
            recorded.add((name: pName, isKeyParam: true));
          } else {
            final anyMatch = RegExp(r'([A-Za-z_]\w*)$').firstMatch(lhs);
            recorded.add((name: anyMatch?.group(1) ?? '', isKeyParam: false));
          }
        }

        bool isInsideNestedFn(int absPos) => rawFnScopes.any(
          (other) =>
              other.declOffset > raw.declOffset &&
              other.bodyEnd <= raw.bodyEnd &&
              absPos >= other.declOffset &&
              absPos <= other.bodyEnd,
        );

        final localVarDecls = <String, List<String>>{};
        for (final m in varDeclPattern.allMatches(raw.body)) {
          if (isInsideNestedFn(raw.bodyOffset + m.start)) continue;
          localVarDecls
              .putIfAbsent(m.group(1)!, () => <String>[])
              .add(m.group(2)!.trim());
        }

        final provenFixed = <String>{...baseFixedKeyIds};
        final localDynPrefixes = <String>{...baseDynamicPrefixIds};
        final localCollections = <String>{
          ...baseRegistryCollections,
          ...validCollectionParams,
        };

        var changed = true;
        while (changed) {
          changed = false;
          for (final entry in localVarDecls.entries) {
            final id = entry.key;
            if (!localDynPrefixes.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (rhs) => evalDynamicPrefixExpr(rhs, localDynPrefixes),
                )) {
              localDynPrefixes.add(id);
              changed = true;
            } else if (!provenFixed.contains(id) &&
                !localDynPrefixes.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (rhs) => evalRegistryKeyExpr(
                    rhs,
                    <String>{...provenFixed, ...validKeyParams},
                    localDynPrefixes,
                    baseRegistryFns,
                  ),
                )) {
              provenFixed.add(id);
              changed = true;
            }
            if (!localCollections.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (rhs) => evalRegistryCollectionExpr(
                    rhs,
                    <String>{...provenFixed, ...validKeyParams},
                    localDynPrefixes,
                    localCollections,
                    baseRegistryFns,
                  ),
                )) {
              localCollections.add(id);
              changed = true;
            }
          }
        }
        for (final entry in localVarDecls.entries) {
          final id = entry.key;
          final okKey = entry.value.every(
            (rhs) => evalRegistryKeyExpr(
              rhs,
              <String>{...provenFixed, ...validKeyParams},
              localDynPrefixes,
              baseRegistryFns,
            ),
          );
          final okDyn = entry.value.every(
            (rhs) => evalDynamicPrefixExpr(rhs, localDynPrefixes),
          );
          final okCol = entry.value.every(
            (rhs) => evalRegistryCollectionExpr(
              rhs,
              <String>{...provenFixed, ...validKeyParams},
              localDynPrefixes,
              localCollections,
              baseRegistryFns,
            ),
          );
          if (!okKey && !okCol) provenFixed.remove(id);
          if (!okDyn) localDynPrefixes.remove(id);
        }

        final forKeyRanges = <({String id, int start, int end})>[];
        for (final fm in RegExp(r'\bfor\s*\(').allMatches(raw.body)) {
          if (isInsideNestedFn(raw.bodyOffset + fm.start)) continue;
          final openParen = fm.end - 1;
          final forHeader = extractBalancedCallArgs(raw.body, openParen);
          if (forHeader == null) continue;
          final inMatch = RegExp(
            r'^(?:final|var|String)\s+(?:String\s+)?([A-Za-z_]\w*)\s+in\s+([\s\S]+)$',
          ).firstMatch(forHeader.trim());
          if (inMatch == null) continue;
          final loopVar = inMatch.group(1)!;
          final iterExpr = inMatch.group(2)!.trim();
          if (!evalRegistryCollectionExpr(
            iterExpr,
            <String>{...provenFixed, ...validKeyParams},
            localDynPrefixes,
            localCollections,
            baseRegistryFns,
          )) {
            continue;
          }
          var afterFor = openParen + forHeader.length + 2;
          while (afterFor < raw.body.length &&
              RegExp(r'\s').hasMatch(raw.body[afterFor])) {
            afterFor++;
          }
          int rangeEnd = raw.body.length;
          if (afterFor < raw.body.length && raw.body[afterFor] == '{') {
            final block = extractBalancedDelimited(
              raw.body,
              afterFor,
              '{',
              '}',
            );
            if (block != null) {
              rangeEnd = afterFor + block.length + 2;
            }
          } else {
            // Single-statement or collection-`for` element: scan to top-level
            // `,`, `;`, `}`, or `]`.
            var p = 0, b = 0, c = 0;
            var k = afterFor;
            while (k < raw.body.length) {
              final ch = raw.body[k];
              if (ch == '\'' || ch == '"') {
                final q = raw.body.startsWith("'''", k)
                    ? "'''"
                    : (raw.body.startsWith('"""', k) ? '"""' : ch);
                k += q.length;
                while (k < raw.body.length) {
                  if (raw.body.startsWith(q, k)) {
                    k += q.length;
                    break;
                  }
                  if (raw.body[k] == '\\' && k + 1 < raw.body.length) {
                    k += 2;
                    continue;
                  }
                  k++;
                }
                continue;
              }
              if (ch == '(') {
                p++;
              } else if (ch == ')') {
                if (p == 0) break;
                p--;
              } else if (ch == '[') {
                b++;
              } else if (ch == ']') {
                if (b == 0) break;
                b--;
              } else if (ch == '{') {
                c++;
              } else if (ch == '}') {
                if (c == 0) break;
                c--;
              } else if ((ch == ';' || ch == ',') &&
                  p == 0 &&
                  b == 0 &&
                  c == 0) {
                rangeEnd = k + 1;
                break;
              }
              k++;
            }
            if (rangeEnd == raw.body.length) rangeEnd = k;
          }
          forKeyRanges.add((
            id: loopVar,
            start: raw.bodyOffset + afterFor,
            end: raw.bodyOffset + rangeEnd,
          ));
        }

        fnScopes.add((
          name: raw.name,
          declOffset: raw.declOffset,
          bodyOffset: raw.bodyOffset,
          bodyEnd: raw.bodyEnd,
          body: raw.body,
          params: recorded,
          validKeyParams: validKeyParams,
          provenFixedKeyIds: provenFixed,
          localOnlyProvenFixedKeyIds: provenFixed.difference(baseFixedKeyIds),
          dynamicPrefixIds: localDynPrefixes,
          collections: localCollections,
          forKeyRanges: forKeyRanges,
        ));
      }

      int? innermostScopeIndexAt(int offset) {
        int? bestIdx;
        var bestSpan = 1 << 30;
        for (var i = 0; i < fnScopes.length; i++) {
          final sc = fnScopes[i];
          if (offset >= sc.bodyOffset && offset <= sc.bodyEnd) {
            final span = sc.bodyEnd - sc.bodyOffset;
            if (span < bestSpan) {
              bestSpan = span;
              bestIdx = i;
            }
          }
        }
        return bestIdx;
      }

      bool isValidKeyExprAt(String expr, int absOffset) {
        final idx = innermostScopeIndexAt(absOffset);
        if (idx == null) {
          return evalRegistryKeyExpr(
            expr,
            baseFixedKeyIds,
            baseDynamicPrefixIds,
            baseRegistryFns,
          );
        }
        final sc = fnScopes[idx];
        final activeKeys = <String>{
          ...sc.provenFixedKeyIds,
          ...sc.validKeyParams,
          for (final r in sc.forKeyRanges)
            if (absOffset >= r.start && absOffset <= r.end) r.id,
        };
        return evalRegistryKeyExpr(
          expr,
          activeKeys,
          sc.dynamicPrefixIds,
          baseRegistryFns,
        );
      }

      // 5) Fixed-key constants & their aliases must NEVER appear in any string
      //    interpolation or `+` concatenation anywhere in the file.
      final globalFixedRefs = <String>{
        ...fixedKeyRegistryExprs,
        ...externalFixedKeyAliases,
        ...baseFixedKeyIds,
      };
      for (final interp in interpolations) {
        final idx = innermostScopeIndexAt(interp.offset);
        final activeFixedRefs = <String>{
          ...globalFixedRefs,
          if (idx != null) ...fnScopes[idx].localOnlyProvenFixedKeyIds,
        };
        for (final ref in activeFixedRefs) {
          if (RegExp('\\b${RegExp.escape(ref)}\\b').hasMatch(interp.expr)) {
            violations.add(
              '$relPath:${interp.line}: fixed storage key "$ref" cannot be '
              'used in string interpolation',
            );
          }
        }
      }
      for (final ref in globalFixedRefs) {
        final plusPat = RegExp(
          '(?:\\b${RegExp.escape(ref)}\\b\\s*\\+(?![+=])|\\+(?![+=])\\s*\\b${RegExp.escape(ref)}\\b)',
        );
        for (final pm in plusPat.allMatches(codeWithoutCommentsOrStrings)) {
          final ln = lineOfOffset(codeWithoutCommentsOrStrings, pm.start);
          violations.add(
            '$relPath:$ln: fixed storage key "$ref" cannot be concatenated '
            'with "+"',
          );
        }
      }
      for (var i = 0; i < fnScopes.length; i++) {
        final sc = fnScopes[i];
        if (sc.localOnlyProvenFixedKeyIds.isEmpty) continue;
        final slice = codeWithoutCommentsOrStrings.substring(
          sc.bodyOffset,
          sc.bodyEnd,
        );
        for (final ref in sc.localOnlyProvenFixedKeyIds) {
          final plusPat = RegExp(
            '(?:\\b${RegExp.escape(ref)}\\b\\s*\\+(?![+=])|\\+(?![+=])\\s*\\b${RegExp.escape(ref)}\\b)',
          );
          for (final pm in plusPat.allMatches(slice)) {
            final ln = lineOfOffset(
              codeWithoutCommentsOrStrings,
              sc.bodyOffset + pm.start,
            );
            violations.add(
              '$relPath:$ln: fixed storage key "$ref" cannot be concatenated '
              'with "+"',
            );
          }
        }
      }

      // 6) Receiver-independent unique SharedPreferences calls/tear-offs and
      //    prefs-variable `get`/`remove`/`containsKey` across `.` / `?.` / `..` / `?..`.
      const uniquePrefsMethods = <String>{
        'getBool',
        'getInt',
        'getDouble',
        'getString',
        'getStringList',
        'setBool',
        'setInt',
        'setDouble',
        'setString',
        'setStringList',
      };
      const sharedAmbiguousMethods = <String>{'get', 'remove', 'containsKey'};

      bool isRecognizedPrefsReceiverBefore(
        String text,
        int operatorStart,
        String operatorToken,
      ) {
        final directSuffix = text.substring(0, operatorStart).trimRight();
        bool matchesPrefsExprEnd(String candidate) {
          final trimmed = candidate.trimRight();
          if (RegExp(
            r'SharedPreferences\.getInstance\s*\(\s*\)(?:\s*\))*$',
          ).hasMatch(trimmed)) {
            return true;
          }
          final idMatch = RegExp(
            r'(?:^|[^.\w])([A-Za-z_]\w*)(?:\s*!|\s*\))*$',
          ).firstMatch(trimmed);
          if (idMatch != null && prefsVars.contains(idMatch.group(1))) {
            return true;
          }
          return false;
        }

        if (matchesPrefsExprEnd(directSuffix)) return true;

        // For chained cascades (`prefs..reload()..remove('k')`), walk back to
        // the head expression before the first `..` / `?..` at depth 0.
        if (operatorToken == '..' || operatorToken == '?..') {
          var p = 0, b = 0, c = 0;
          var k = operatorStart - 1;
          int? firstCascadePos;
          while (k >= 0) {
            final ch = text[k];
            if (ch == ')') {
              p++;
            } else if (ch == '(') {
              if (p == 0) break;
              p--;
            } else if (ch == ']') {
              b++;
            } else if (ch == '[') {
              if (b == 0) break;
              b--;
            } else if (ch == '}') {
              c++;
            } else if (ch == '{') {
              if (c == 0) break;
              c--;
            } else if (p == 0 && b == 0 && c == 0) {
              if (ch == ';' || ch == '=' && (k == 0 || text[k - 1] != '=')) {
                break;
              }
              if (k >= 1 && text[k] == '.' && text[k - 1] == '.') {
                if (k >= 2 && text[k - 2] == '?') {
                  firstCascadePos = k - 2;
                  k -= 3;
                  continue;
                }
                firstCascadePos = k - 1;
                k -= 2;
                continue;
              }
            }
            k--;
          }
          if (firstCascadePos != null) {
            final head = text.substring(k + 1, firstCascadePos).trimRight();
            if (matchesPrefsExprEnd(head)) return true;
          }
        }
        return false;
      }

      final memberAccessPattern = RegExp(
        r'(\?\.\.|\?\.|\.\.|\.)\s*(get|getBool|getInt|getDouble|getString|getStringList|setBool|setInt|setDouble|setString|setStringList|remove|containsKey)\b',
      );

      // 6a) Tear-off check on `codeWithoutCommentsOrStrings` (never fooled by
      //     string contents).
      for (final tm in memberAccessPattern.allMatches(
        codeWithoutCommentsOrStrings,
      )) {
        final op = tm.group(1)!;
        final meth = tm.group(2)!;
        var next = tm.end;
        while (next < codeWithoutCommentsOrStrings.length &&
            RegExp(r'\s').hasMatch(codeWithoutCommentsOrStrings[next])) {
          next++;
        }
        if (next < codeWithoutCommentsOrStrings.length &&
            codeWithoutCommentsOrStrings[next] == '(') {
          continue;
        }
        final isPrefsTearOff =
            uniquePrefsMethods.contains(meth) ||
            (sharedAmbiguousMethods.contains(meth) &&
                isRecognizedPrefsReceiverBefore(
                  codeWithoutCommentsOrStrings,
                  tm.start,
                  op,
                ));
        if (isPrefsTearOff) {
          final ln = lineOfOffset(codeWithoutCommentsOrStrings, tm.start);
          violations.add(
            '$relPath:$ln: SharedPreferences method tear-off "$op$meth" is '
            'forbidden',
          );
        }
      }

      // 6b) Full-file call argument check on `codeWithoutComments`.
      final helperKeyParamIndices = <String, Set<int>>{};
      for (final cm in memberAccessPattern.allMatches(codeWithoutComments)) {
        // Ensure this match is in real code, not inside a string literal.
        if (cm.start >= codeWithoutCommentsOrStrings.length ||
            !codeWithoutCommentsOrStrings
                .substring(cm.start, cm.end)
                .endsWith(cm.group(2)!)) {
          continue;
        }
        final op = cm.group(1)!;
        final meth = cm.group(2)!;
        var openParen = cm.end;
        while (openParen < codeWithoutComments.length &&
            RegExp(r'\s').hasMatch(codeWithoutComments[openParen])) {
          openParen++;
        }
        if (openParen >= codeWithoutComments.length ||
            codeWithoutComments[openParen] != '(') {
          continue;
        }
        final isPrefsCall =
            uniquePrefsMethods.contains(meth) ||
            (sharedAmbiguousMethods.contains(meth) &&
                isRecognizedPrefsReceiverBefore(
                  codeWithoutComments,
                  cm.start,
                  op,
                ));
        if (!isPrefsCall) continue;

        final rawArgs = extractBalancedCallArgs(codeWithoutComments, openParen);
        if (rawArgs == null) continue;
        final args = splitTopLevelCallArgs(rawArgs);
        if (args.isEmpty) continue;
        final keyArg = args.first;

        final scIdx = innermostScopeIndexAt(cm.start);
        if (scIdx != null) {
          final sc = fnScopes[scIdx];
          for (var idx = 0; idx < sc.params.length; idx++) {
            if (sc.params[idx].isKeyParam && sc.params[idx].name == keyArg) {
              helperKeyParamIndices
                  .putIfAbsent(sc.name, () => <int>{})
                  .add(idx);
            }
          }
        }
        if (!isValidKeyExprAt(keyArg, cm.start)) {
          final ln = lineOfOffset(codeWithoutComments, cm.start);
          violations.add(
            '$relPath:$ln: unregistered storage key expression "$keyArg" in '
            '$op$meth(...)',
          );
        }
      }

      // 7) Check in-file call sites of local helper functions whose positional
      //    `String` parameter is forwarded into a SharedPreferences operation.
      for (var pass = 0; pass < 2; pass++) {
        for (final entry in Map<String, Set<int>>.of(
          helperKeyParamIndices,
        ).entries) {
          final fnName = entry.key;
          final keyParamIndices = entry.value;
          final callPattern = RegExp(
            '\\b${RegExp.escape(fnName)}\\s*(?:<(?:[^<>{};()]|<[^<>{};()]*>)*>\\s*)?\\(',
          );
          for (final cm in callPattern.allMatches(codeWithoutComments)) {
            if (declCallOffsets.contains(cm.start)) continue;
            if (cm.start >= codeWithoutCommentsOrStrings.length ||
                !codeWithoutCommentsOrStrings
                    .substring(cm.start, cm.end)
                    .contains(fnName)) {
              continue;
            }
            final rawArgs = extractBalancedCallArgs(
              codeWithoutComments,
              cm.end - 1,
            );
            if (rawArgs == null) continue;
            final args = splitTopLevelCallArgs(rawArgs);
            final scIdx = innermostScopeIndexAt(cm.start);
            for (final idx in keyParamIndices) {
              if (idx >= args.length) continue;
              final passed = args[idx];
              if (scIdx != null) {
                final sc = fnScopes[scIdx];
                for (var pIdx = 0; pIdx < sc.params.length; pIdx++) {
                  if (sc.params[pIdx].isKeyParam &&
                      sc.params[pIdx].name == passed) {
                    helperKeyParamIndices
                        .putIfAbsent(sc.name, () => <int>{})
                        .add(pIdx);
                  }
                }
              }
              if (pass == 1 && !isValidKeyExprAt(passed, cm.start)) {
                final ln = lineOfOffset(codeWithoutComments, cm.start);
                violations.add(
                  '$relPath:$ln: unregistered storage key expression '
                  '"$passed" passed to $fnName(...)',
                );
              }
            }
          }
        }
      }

      // 8) Resolve simple multi-variable string assembly (e.g.
      //    `const a = 'notebook_'; const b = '${a}v1';` or `a + 'v1'`).
      final resolvedStrings = <String, String>{};
      String? tryEvalStaticString(String rawExpr) {
        final expr = rawExpr.trim();
        if (resolvedStrings.containsKey(expr)) return resolvedStrings[expr];
        if (expr.contains('+') &&
            !expr.startsWith('\'') &&
            !expr.startsWith('"')) {
          final parts = expr.split('+');
          final buf = StringBuffer();
          for (final part in parts) {
            final v = tryEvalStaticString(part);
            if (v == null) return null;
            buf.write(v);
          }
          return buf.toString();
        }
        if ((expr.startsWith('\'') && expr.endsWith('\'')) ||
            (expr.startsWith('"') && expr.endsWith('"'))) {
          var body = expr.substring(1, expr.length - 1);
          var unresolved = false;
          body = body.replaceAllMapped(
            RegExp(r'\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))'),
            (Match im) {
              final ref = im.group(1) ?? im.group(2)!;
              final val = resolvedStrings[ref];
              if (val == null) {
                unresolved = true;
                return '';
              }
              return val;
            },
          );
          return unresolved ? null : body;
        }
        return null;
      }

      for (var pass = 0; pass < 3; pass++) {
        for (final entry in allVarDeclsForStaticEval.entries) {
          if (entry.value.length != 1) continue;
          final val = tryEvalStaticString(entry.value.single);
          if (val != null) {
            resolvedStrings[entry.key] = val;
          }
        }
      }
      for (final entry in resolvedStrings.entries) {
        final value = entry.value;
        if (registeredKeys.contains(value)) {
          violations.add(
            '$relPath: assembled registered key literal "$value" in "${entry.key}"',
          );
        }
      }

      return violations;
    }

    List<String> detectKeyLiteralViolations(String relPath, String source) {
      final lexed = lexDartSource(source);
      final found = <String>[];
      for (final seg in lexed.stringSegments) {
        final value = seg.text;
        if (value.isEmpty) continue;
        if (registeredKeys.contains(value)) {
          found.add('$relPath:${seg.line}: registered key literal "$value"');
          continue;
        }
        var matchedPrefix = false;
        for (final prefix in dynamicPrefixes) {
          if (value.contains(prefix)) {
            found.add(
              '$relPath:${seg.line}: dynamic storage prefix "$prefix" in "$value"',
            );
            matchedPrefix = true;
            break;
          }
        }
        if (matchedPrefix) continue;
        if (value.endsWith(StorageKeyRegistry.singleRecoverySuffix) ||
            value.endsWith(StorageKeyRegistry.historyRecoverySuffix)) {
          found.add(
            '$relPath:${seg.line}: recovery backup key suffix in "$value"',
          );
        }
      }
      found.addAll(
        detectStorageCallKeyViolations(
          relPath,
          lexed.codeWithoutComments,
          lexed.codeWithoutCommentsOrStrings,
          lexed.interpolations,
        ),
      );
      return found;
    }

    final sharedPrefsPackagePattern = RegExp(r'package:shared_preferences/');
    final sharedPrefsSymbolPattern = RegExp(
      r'\bSharedPreferences(?:Async|WithCache|StorePlatform)?\b',
    );

    bool usesSharedPreferences(String source) {
      final lexed = lexDartSource(source);
      return sharedPrefsPackagePattern.hasMatch(lexed.codeWithoutComments) ||
          sharedPrefsSymbolPattern.hasMatch(lexed.codeWithoutCommentsOrStrings);
    }

    // Self-test the guard scanners against false-green edge cases.
    expect(
      detectKeyLiteralViolations(
        'synthetic.dart',
        "// 'chaoxing_journal_v2'\n"
            '/* "notebook_v1" */\n'
            "const x = 'safe';\n"
            'static const _k = StorageKeyRegistry.notebookV1;\n'
            'static const _p = StorageKeyRegistry.journalAccountArchivePrefix;\n'
            'Future<void> ok(SharedPreferences prefs, Map<String, Object?> m, String id) async {\n'
            "  if (m.containsKey('owner')) m.remove('alternateKey');\n"
            "  await prefs.setString(_k, 'payload');\n"
            "  await prefs.setString(StorageKeyRegistry.homeFiltersV1, 'payload');\n"
            r"  await prefs.setString('$_p$id', 'payload');"
            '\n'
            r"  await prefs.setString('${StorageKeyRegistry.notificationScheduleV2JournalPrefix}${id}', 'payload');"
            '\n'
            '}',
      ),
      isEmpty,
    );

    // Exact 4 review regression fixtures (R1 two controls + R2 two bypasses),
    // verified both standalone and appended to a real repository class file.
    const r1ControlAdjacentSnippet =
        'Future<void> c2GuardProbeAdjacent(SharedPreferences prefs) async {\n'
        "  await prefs.setString('notebook_' 'v1', 'fixture');\n"
        '}';
    const r1ControlUnregisteredSnippet =
        'Future<void> c2GuardProbeUnregistered(SharedPreferences prefs) async {\n'
        "  await prefs.setString('c2_unregistered_setting_v1', 'fixture');\n"
        '}';
    const r1CombinedControlVerbatim =
        'Future<void> reviewStorageControl(SharedPreferences prefs) async {\n'
        "  await prefs.setString('notebook_' 'v1', 'fixture');\n"
        "  await prefs.setString('c2_unregistered_setting_v1', 'fixture');\n"
        '}';
    const r2NullablePrefsVerbatim =
        'Future<bool>? reviewStorageOptional(SharedPreferences? prefs) =>\n'
        "    prefs?.setString('c2_unregistered_setting_v1', 'fixture');";
    const r2FixedKeySuffixVerbatim =
        'Future<void> reviewStorageDraft(SharedPreferences prefs) async {\n'
        '  const baseKey = StorageKeyRegistry.notebookV1;\n'
        r"  await prefs.setString('${baseKey}_draft', 'fixture');"
        '\n'
        '}';

    final campusRepoTemplate = File(
      '${libDir.path}/src/local/shared_prefs_campus_cache_repository.dart',
    ).readAsStringSync();
    for (final reviewFixture in <String>[
      r1ControlAdjacentSnippet,
      r1ControlUnregisteredSnippet,
      r2NullablePrefsVerbatim,
      r2FixedKeySuffixVerbatim,
    ]) {
      expect(
        detectKeyLiteralViolations('synthetic.dart', reviewFixture),
        isNotEmpty,
        reason: 'Standalone review fixture was not blocked:\n$reviewFixture',
      );
      expect(
        detectKeyLiteralViolations(
          'local_app/src/local/shared_prefs_campus_cache_repository.dart',
          '$campusRepoTemplate\n$reviewFixture\n',
        ),
        isNotEmpty,
        reason:
            'Embedded review fixture in repository class was not blocked:\n'
            '$reviewFixture',
      );
    }
    expect(
      detectKeyLiteralViolations(
        'local_app/src/local/shared_prefs_campus_cache_repository.dart',
        '$campusRepoTemplate\n$r1CombinedControlVerbatim\n',
      ),
      hasLength(greaterThanOrEqualTo(2)),
    );

    for (final badSnippet in <String>[
      "const k = 'chaoxing_journal_v2';",
      'const k = "notebook_v1";',
      "const k = r'sync_report_v1';",
      "const k = '''cloud_sync_meta_v1''';",
      r"const k = 'chaoxing_\x6aournal_v2';",
      r"final k = 'outer ${fn('pinned_assignments_v2')}';",
      r"final k = 'journal_account_archive_$hash';",
      "const k = 'custom_slot_recovery_backup';",
      "Future<void> p1(SharedPreferences prefs) async { await prefs.setString('notebook_' 'v1', 'v'); }",
      "const k = 'notebook_' /* split */ \"v1\";",
      "const k = 'notebook_' + 'v1';",
      "Future<void> p2(SharedPreferences prefs) async { await prefs.setString('c2_unregistered_setting_v1', 'v'); }",
      "const _u = 'c2_unregistered_setting_v1'; Future<void> p3(SharedPreferences prefs) async { await prefs.setString(_u, 'v'); }",
      r"Future<void> p4(SharedPreferences prefs, String id) async { await prefs.setString('c2_unregistered_$id', 'v'); }",
      "Future<void> p5(SharedPreferences prefs) async { prefs.get('c2_unregistered'); }",
      "Future<void> p6(SharedPreferences prefs) async { await prefs.remove('c2_unregistered'); }",
      "Future<void> p7(SharedPreferences prefs) async { prefs.containsKey('c2_unregistered'); }",
      "Future<void> _h(SharedPreferences p, String key) => p.setString(key, 'v'); Future<void> p8(SharedPreferences p) => _h(p, 'c2_unregistered');",
      "Future<void> p9() async { await (await SharedPreferences.getInstance()).remove('c2_unregistered'); }",
      r"const _a = 'notebook_'; const _b = '${_a}v1';",
      "const _a = 'notebook_'; const _b = _a + 'v1';",
      // Receiver-independent unique methods & `?.` / `..` / `?..` / tear-offs:
      "void n1(SharedPreferences? p) { p?.remove('c2_unregistered'); }",
      "void n2(SharedPreferences p) { p..setString('c2_unregistered', 'v'); }",
      "void n3(SharedPreferences? p) { p?..remove('c2_unregistered'); }",
      "void n4(SharedPreferences p) { p..reload()..remove('c2_unregistered'); }",
      "void n5(Object holder) { (holder as dynamic).setString('c2_unregistered', 'v'); }",
      'Object? t1(SharedPreferences p) => p.setString;',
      'Object? t2(SharedPreferences? p) => p?.remove;',
      // Fixed-key interpolation/concatenation & dynamic-prefix extra literals:
      r"const _fk = StorageKeyRegistry.notebookV1; const _bad = '$_fk$suffix';",
      "const _fk = StorageKeyRegistry.notebookV1; final _bad = _fk + '_draft';",
      r"void d1(SharedPreferences p, String id) { const _dp = StorageKeyRegistry.journalAccountArchivePrefix; p.setString('${_dp}extra_$id', 'v'); }",
      r"void d2(SharedPreferences p, String id) { const _dp = StorageKeyRegistry.journalAccountArchivePrefix; p.setString('$_dp${id}_tail', 'v'); }",
      "void d3(SharedPreferences p) { p.setString(StorageKeyRegistry.journalAccountArchivePrefix, 'v'); }",
      "void d4(SharedPreferences p) { p.setString(StorageKeyRegistry.singleRecoverySuffix, 'v'); }",
    ]) {
      expect(
        detectKeyLiteralViolations('synthetic.dart', badSnippet),
        isNotEmpty,
        reason: 'Key literal guard failed to detect: $badSnippet',
      );
    }

    // Verify documented "已知限制" behaviors stay truthful to actual scanner behavior.
    for (final documentedLimitationSnippet in <String>[
      "void l1(SharedPreferences prefs) { (prefs as dynamic).remove('c2_unregistered'); }",
      "void l2(SharedPreferences p, String key) { final alias = key; p.setString(alias, 'v'); } void callL2(SharedPreferences p) => l2(p, 'c2_unregistered');",
      "Map<String, String> l3() => <String, String>{['notebook', 'v1'].join('_'): 'v'};",
      r"void l4(SharedPreferences p) { const _dp = StorageKeyRegistry.journalAccountArchivePrefix; const custom = 'runtime_slot'; p.setString('$_dp$custom', 'v'); }",
    ]) {
      expect(
        detectKeyLiteralViolations(
          'synthetic.dart',
          documentedLimitationSnippet,
        ),
        isEmpty,
        reason:
            'Documented known-limitation snippet changed behavior; keep the '
            'file-header "已知限制" comment synchronized:\n'
            '$documentedLimitationSnippet',
      );
    }
    expect(
      usesSharedPreferences(
        "// import 'package:shared_preferences/shared_preferences.dart';\n"
        "const copy = 'Android 使用加密 SharedPreferences';\n"
        'const encryptedSharedPreferences = true;',
      ),
      isFalse,
    );
    expect(
      usesSharedPreferences(
        "import 'package:shared_preferences/shared_preferences.dart';",
      ),
      isTrue,
    );
    expect(
      usesSharedPreferences('Future<void> f(SharedPreferences p) async {}'),
      isTrue,
    );

    const registryFileRel =
        'journal_data/src/registry/storage_key_registry.dart';
    const allowedSharedPreferencesLibFiles = <String>{
      'local_app/src/demo/demo_memory_storage.dart',
      'local_app/src/local/local_assignment_repository.dart',
      'local_app/src/local/native_shared_prefs_adapter.dart',
      'local_app/src/local/reminder_and_background_prefs_codec.dart',
      'local_app/src/local/shared_prefs_campus_cache_repository.dart',
      'local_app/src/local/shared_prefs_device_settings_repository.dart',
      'local_app/src/local/shared_prefs_notification_ledger_repository.dart',
      'local_app/src/local/shared_prefs_personal_state_direct_writes_repository.dart',
      'local_app/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart',
      'local_app/src/local/shared_prefs_sync_metadata_repository.dart',
    };

    final keyLiteralViolations = <String>[];
    final sharedPrefsViolations = <String>[];
    final seenAllowedSharedPrefsFiles = <String>{};

    for (final entry in workspaceLibDirs.entries) {
      final dir = entry.value;
      if (!dir.existsSync()) continue;
      for (final file
          in dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, dir)}';
        final text = file.readAsStringSync();
        if (rel != registryFileRel) {
          keyLiteralViolations.addAll(detectKeyLiteralViolations(rel, text));
        }
        final hasSharedPrefs = usesSharedPreferences(text);
        if (allowedSharedPreferencesLibFiles.contains(rel)) {
          if (hasSharedPrefs) {
            seenAllowedSharedPrefsFiles.add(rel);
          }
        } else if (hasSharedPrefs) {
          sharedPrefsViolations.add(rel);
        }
      }
    }

    expect(
      keyLiteralViolations,
      isEmpty,
      reason:
          'Physical storage key literals outside StorageKeyRegistry are '
          'forbidden:\n${keyLiteralViolations.join('\n')}',
    );
    expect(
      sharedPrefsViolations,
      isEmpty,
      reason:
          'package:shared_preferences / SharedPreferences usage outside the '
          'repository implementation layer and NativeSharedPrefsAdapter is '
          'forbidden:\n${sharedPrefsViolations.join('\n')}',
    );
    expect(
      seenAllowedSharedPrefsFiles,
      equals(allowedSharedPreferencesLibFiles),
      reason:
          'Remove stale entries from allowedSharedPreferencesLibFiles when a '
          'file stops using SharedPreferences.',
    );
  });
}
