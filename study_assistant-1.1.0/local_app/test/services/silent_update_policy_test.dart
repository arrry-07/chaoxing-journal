import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_version.dart';

import '../support/test_assembler.dart';

Map<String, dynamic> release(
  String name, {
  bool draft = false,
  bool prerelease = false,
}) => {
  'tag_name': 'v$name',
  'draft': draft,
  'prerelease': prerelease,
  'assets': [
    {
      'name': 'chaoxing-journal-$name.apk',
      'size': 123,
      'browser_download_url':
          '${AppUpdateService.releasesUrl}/download/v$name/chaoxing-journal-$name.apk',
      'digest': 'sha256:${'a' * 64}',
    },
  ],
};

String nextPatchVersion() {
  final parts = AppVersion.name.split('.').map(int.parse).toList();
  return '${parts[0]}.${parts[1]}.${parts[2] + 1}';
}

String nextMinorVersion() {
  final parts = AppVersion.name.split('.').map(int.parse).toList();
  return '${parts[0]}.${parts[1] + 1}.0';
}

String nextMajorVersion() {
  final major = int.parse(AppVersion.name.split('.').first);
  return '${major + 1}.0.0';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.empty());

  test(
    'manual intent suppresses a concurrent iteration startup prompt',
    () async {
      final gate = Completer<void>();
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) async {
              final startup = !gate.isCompleted;
              if (startup) await gate.future;
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: [release(nextMinorVersion())],
                ),
              );
            },
          ),
        );
      final task = JournalTestHarness.createAppUpdateController(
        service: AppUpdateService(dio: dio),
      );
      addTearDown(task.dispose);
      final startup = task.checkOnStartup();
      await Future<void>.delayed(Duration.zero);
      final manual = task.check();
      gate.complete();
      expect(await startup, false);
      await manual;
      expect(task.update?.versionName, nextMinorVersion());
    },
  );

  test(
    'manual click during startup waits then checks the patch list',
    () async {
      final gate = Completer<void>();
      final current = AppVersion.name;
      final nextPatch = nextPatchVersion();
      final paths = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) async {
              paths.add(o.uri.path);
              final startup = !gate.isCompleted;
              if (startup) await gate.future;
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: o.uri.path.endsWith('/latest')
                      ? release(current)
                      : [release(nextPatch)],
                ),
              );
            },
          ),
        );
      final task = JournalTestHarness.createAppUpdateController(
        service: AppUpdateService(dio: dio),
      );
      addTearDown(task.dispose);
      final startup = task.checkOnStartup();
      await Future<void>.delayed(Duration.zero);
      final manual = task.check();
      gate.complete();
      expect(await startup, false);
      await manual;
      expect(task.update?.versionName, nextPatch);
      expect(paths, [
        '/repos/arrry-07/chaoxing-journal/releases/latest',
        '/repos/arrry-07/chaoxing-journal/releases',
      ]);
    },
  );

  test('late startup check never replaces a manual candidate', () async {
    var calls = 0;
    final nextPatch = nextPatchVersion();
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            calls++;
            expect(o.uri.path.endsWith('/latest'), false);
            h.resolve(
              Response(
                requestOptions: o,
                statusCode: 200,
                data: [release(nextPatch)],
              ),
            );
          },
        ),
      );
    final task = JournalTestHarness.createAppUpdateController(
      service: AppUpdateService(dio: dio),
    );
    addTearDown(task.dispose);
    await task.check();
    expect(await task.checkOnStartup(), false);
    expect(task.update!.versionName, nextPatch);
    expect(calls, 1);
  });

  test(
    'startup checks latest only and leaves non-latest patches to manual check',
    () async {
      final current = AppVersion.name;
      final nextPatch = nextPatchVersion();
      final paths = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              paths.add(o.uri.path);
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: o.uri.path.endsWith('/latest')
                      ? release(current)
                      : [release(nextPatch), release(current)],
                ),
              );
            },
          ),
        );
      final task = JournalTestHarness.createAppUpdateController(
        service: AppUpdateService(dio: dio),
      );
      addTearDown(task.dispose);
      expect(await task.checkOnStartup(), false);
      expect(task.showBanner, false);
      expect(task.update, isNull);
      await task.check();
      expect(task.update!.versionName, nextPatch);
      expect(paths, [
        '/repos/arrry-07/chaoxing-journal/releases/latest',
        '/repos/arrry-07/chaoxing-journal/releases',
      ]);
    },
  );

  for (final row in [
    (nextPatchVersion(), true),
    (nextMinorVersion(), true),
    (nextMajorVersion(), true),
  ]) {
    test('startup iteration gate for ${row.$1}', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              expect(o.uri.path.endsWith('/releases/latest'), true);
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: release(row.$1),
                ),
              );
            },
          ),
        );
      final task = JournalTestHarness.createAppUpdateController(
        service: AppUpdateService(dio: dio),
      );
      addTearDown(task.dispose);
      expect(await task.checkOnStartup(), row.$2);
      expect(task.showBanner, false);
      if (!row.$2) expect(task.update, isNull);
    });
  }

  test(
    'ignored iteration remains silent but manual check can offer it',
    () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) => h.resolve(
              Response(
                requestOptions: o,
                statusCode: 200,
                data: o.uri.path.endsWith('/latest')
                    ? release(nextMinorVersion())
                    : [release(nextMinorVersion())],
              ),
            ),
          ),
        );
      final service = AppUpdateService(dio: dio);
      final first = JournalTestHarness.createAppUpdateController(
        service: service,
      );
      addTearDown(first.dispose);
      await first.check();
      expect(await first.ignoreCurrentVersion(), true);
      final second = JournalTestHarness.createAppUpdateController(
        service: service,
      );
      addTearDown(second.dispose);
      expect(await second.checkOnStartup(), false);
      await second.check();
      expect(second.update!.versionName, nextMinorVersion());
    },
  );

  test(
    'manual reads all pages, excludes draft/prerelease and sorts by version',
    () async {
      final pages = <int>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              expect(o.queryParameters['per_page'], 100);
              final page = o.queryParameters['page'] as int;
              pages.add(page);
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: page == 1
                      ? List.generate(100, (_) => release('1.0.0'))
                      : [
                          release('99.0.0', draft: true),
                          release('98.0.0', prerelease: true),
                          release('1.7.4'),
                          release(nextMinorVersion()),
                          release('1.7.4'),
                        ],
                ),
              );
            },
          ),
        );
      final result = await AppUpdateService(
        dio: dio,
      ).checkConfigured(currentVersionCode: AppVersion.code);
      expect(result.update!.versionName, nextMinorVersion());
      expect(pages, [1, 2]);
    },
  );

  for (final malformed in [true, false]) {
    test(
      'highest version ${malformed ? 'bad digest' : 'missing apk'} does not fall back',
      () async {
        final newest = release(nextMajorVersion());
        if (malformed) {
          (newest['assets'] as List).single['digest'] = 'bad';
        } else {
          newest['assets'] = [];
        }
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (o, h) => h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: [release(nextMinorVersion()), newest],
                ),
              ),
            ),
          );
        final result = await AppUpdateService(
          dio: dio,
        ).checkConfigured(currentVersionCode: AppVersion.code);
        expect(result.update, isNull);
        expect(
          result.status,
          malformed
              ? UpdateCheckStatus.invalidManifest
              : UpdateCheckStatus.packageUnavailable,
        );
      },
    );
  }

  test(
    'pagination failure reports failure instead of a candidate from page one',
    () async {
      final dio = Dio(BaseOptions(validateStatus: (_) => true))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) => h.resolve(
              Response(
                requestOptions: o,
                statusCode: o.queryParameters['page'] == 1 ? 200 : 503,
                data: List.generate(100, (_) => release(nextMinorVersion())),
              ),
            ),
          ),
        );
      final result = await AppUpdateService(
        dio: dio,
      ).checkConfigured(currentVersionCode: AppVersion.code);
      expect(result.status, UpdateCheckStatus.networkError);
      expect(result.update, isNull);
    },
  );
}
