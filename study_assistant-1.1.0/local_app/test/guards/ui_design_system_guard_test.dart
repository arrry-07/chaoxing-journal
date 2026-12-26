// UI design-system static/behavior guard suite.
//
// Note on the P1 UI scale literal ratchet (`_countUiScaleLiterals`):
// This guard uses a balanced-parenthesis regex counter (mirroring
// `scripts/check_governance_ratchets.py`), not a full Dart AST parser.
// Known non-tracked forms accepted against the current repository baseline:
// - Dynamic/arithmetic/conditional expressions inside spacing/radius/duration
//   arguments (e.g. `bottom: pad + 16`, `vertical: compact ? 3 : 7`,
//   `Duration(milliseconds: _pressed ? 120 : 180)`, `Radius.circular(s * 0.18)`).
// - Indirect variables/constants or helper return values (e.g. `const g = 14.0;
//   EdgeInsets.all(g)`).
// - `SizedBox` with `child:` and `SizedBox.square(...)` (fixed widget sizing,
//   not spacing gaps).
// - Non-millisecond `Duration` units (`days`/`hours`/`minutes`/`seconds`/
//   `microseconds`).
// - Scientific-notation literals (`1e2`), `Radius.elliptical(...)`, or
//   constructor tear-offs not used in this repository.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/app/journal_motion.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/coursework_status_pill.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_manual_sections.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_buttons.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_context_menu.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_empty_state.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_expansion_tile.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_feature_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_floating_detail_header.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_floating_nav_bar.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_modal_sheet.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_segmented_control.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_subpage_scaffold.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart';
import 'package:study_assistant_mobile/src/domain/scope/journal_scope.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

class _Notifications extends LocalNotificationService {
  @override
  Future<void> cancelPrivateSchedules() async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}
}

class _Snapshot extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

class _Session extends SecureSessionStore {
  @override
  Future<String?> readChaoxingAccount() async => 'student-ui-guard';

  @override
  Future<String?> readChaoxingPassword() async => 'secret';

  @override
  Future<String?> readChaoxingDisplayName() async => '手记同学';

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
}

Future<JournalControllers> _seededStore(DateTime now) async {
  SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 0});
  FlutterSecureStorage.setMockInitialValues({});
  final (:controllers, :repository) = assembleLocalJournalControllers(
    sessionStore: _Session(),
    notificationService: _Notifications(),
    widgetSnapshotService: _Snapshot(),
  );
  await controllers.restoreSession();
  await repository.mergeAndSave([
    Assignment(
      id: 'cx:work:1:2:due-today',
      courseName: '数据结构',
      title: '红黑树实验报告',
      deadlineAt: now.add(const Duration(hours: 4)),
      deadlineTrusted: true,
      requirementsText: '提交 PDF 报告与核心代码',
      status: 'pending',
      lastSyncedAt: now,
    ),
    Assignment(
      id: 'cx:work:1:2:overdue',
      courseName: '高等数学',
      title: '定积分练习',
      deadlineAt: now.subtract(const Duration(days: 1)),
      deadlineTrusted: true,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: now,
    ),
    Assignment(
      id: 'cx:work:1:2:done',
      courseName: '大学英语',
      title: 'Unit 4 阅读反思',
      deadlineAt: now.add(const Duration(days: 2)),
      deadlineTrusted: true,
      requirementsText: '',
      status: 'submitted',
      lastSyncedAt: now,
    ),
  ]);
  await controllers.restoreSession();
  return controllers;
}

Directory _resolveLibDir() {
  final direct = Directory('lib');
  if (direct.existsSync()) return direct;
  final nested = Directory('study_assistant-1.1.0/local_app/lib');
  if (nested.existsSync()) return nested;
  throw StateError('Unable to locate lib from cwd ${Directory.current.path}');
}

Directory _resolveFeaturesDir() {
  final direct = Directory('lib/src/features');
  if (direct.existsSync()) return direct;
  final nested = Directory('study_assistant-1.1.0/local_app/lib/src/features');
  if (nested.existsSync()) return nested;
  throw StateError(
    'Unable to locate lib/src/features from cwd ${Directory.current.path}',
  );
}

List<File> _dartFiles(Directory dir) =>
    dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

bool _isIdentifierChar(int codeUnit) =>
    (codeUnit >= 0x30 && codeUnit <= 0x39) ||
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
    codeUnit == 0x5F ||
    codeUnit == 0x24;

void _writeMasked(StringBuffer? out, String source, int start, int end) {
  if (out == null) return;
  for (var k = start; k < end; k++) {
    out.write(source[k] == '\n' ? '\n' : ' ');
  }
}

/// Scans a Dart comment or string literal starting at [index], returning its
/// exclusive end offset (or [index] unchanged if none starts there).
///
/// When [out] is non-null, writes a masked copy of the scanned span into [out]
/// that preserves newlines/column offsets while keeping Dart code inside
/// non-raw `${...}` interpolations intact.
int _scanDartCommentOrString(String source, int index, StringBuffer? out) {
  final len = source.length;
  if (index >= len) return index;
  if (source.startsWith('//', index)) {
    final nl = source.indexOf('\n', index + 2);
    final end = nl == -1 ? len : nl + 1;
    _writeMasked(out, source, index, end);
    return end;
  }
  if (source.startsWith('/*', index)) {
    var depth = 1;
    var pos = index + 2;
    while (pos < len && depth > 0) {
      if (source.startsWith('/*', pos)) {
        depth++;
        pos += 2;
      } else if (source.startsWith('*/', pos)) {
        depth--;
        pos += 2;
      } else {
        pos++;
      }
    }
    _writeMasked(out, source, index, pos);
    return pos;
  }
  var raw = false;
  var pos = index;
  if (source[pos] == 'r' &&
      (pos == 0 || !_isIdentifierChar(source.codeUnitAt(pos - 1))) &&
      pos + 1 < len &&
      (source[pos + 1] == "'" || source[pos + 1] == '"')) {
    raw = true;
    pos++;
  }
  final ch = source[pos];
  if (ch != "'" && ch != '"') return index;
  final triple =
      pos + 2 < len && source[pos + 1] == ch && source[pos + 2] == ch;
  final delim = triple ? ch * 3 : ch;
  pos += delim.length;
  _writeMasked(out, source, index, pos);
  while (pos < len) {
    if (!raw && source[pos] == r'\') {
      final end = pos + 1 < len ? pos + 2 : len;
      _writeMasked(out, source, pos, end);
      pos = end;
      continue;
    }
    if (source.startsWith(delim, pos)) {
      final end = pos + delim.length;
      _writeMasked(out, source, pos, end);
      return end;
    }
    if (!raw && source.startsWith(r'${', pos)) {
      _writeMasked(out, source, pos, pos + 2);
      pos += 2;
      var braceDepth = 1;
      while (pos < len && braceDepth > 0) {
        final next = _scanDartCommentOrString(source, pos, out);
        if (next > pos) {
          pos = next;
          continue;
        }
        final c = source[pos];
        if (c == '{') {
          braceDepth++;
          out?.write('{');
        } else if (c == '}') {
          braceDepth--;
          out?.write(braceDepth == 0 ? ' ' : '}');
        } else {
          out?.write(c);
        }
        pos++;
      }
      continue;
    }
    out?.write(source[pos] == '\n' ? '\n' : ' ');
    pos++;
  }
  return len;
}

/// Advances past a Dart comment or string literal starting at [index], or
/// returns [index] unchanged if none starts there.
int _skipDartCommentOrString(String source, int index) =>
    _scanDartCommentOrString(source, index, null);

String _stripDartCommentsAndStrings(String source) {
  final len = source.length;
  final out = StringBuffer();
  var i = 0;
  while (i < len) {
    final next = _scanDartCommentOrString(source, i, out);
    if (next > i) {
      i = next;
      continue;
    }
    out.write(source[i]);
    i++;
  }
  return out.toString();
}

List<String> _findRawShowModalBottomSheetViolations(
  String source,
  String filePath,
) {
  final stripped = _stripDartCommentsAndStrings(source);
  final rawLines = source.split('\n');
  final violations = <String>[];
  final identRe = RegExp(r'\bshowModalBottomSheet\b');
  final len = stripped.length;

  int skipWhitespace(int pos) {
    while (pos < len) {
      final ch = stripped[pos];
      if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
        pos++;
      } else {
        break;
      }
    }
    return pos;
  }

  for (final match in identRe.allMatches(stripped)) {
    var pos = skipWhitespace(match.end);
    if (pos < len && stripped[pos] == '<') {
      var depth = 1;
      pos++;
      while (pos < len && depth > 0) {
        final ch = stripped[pos];
        if (ch == ';') break;
        if (ch == '<') {
          depth++;
        } else if (ch == '>') {
          depth--;
        }
        pos++;
      }
      if (depth != 0) continue;
      pos = skipWhitespace(pos);
    }
    if (pos < len && stripped[pos] == '(') {
      final line =
          '\n'.allMatches(stripped.substring(0, match.start)).length + 1;
      violations.add('$filePath:$line: ${rawLines[line - 1].trimLeft()}');
    }
  }
  return violations;
}

/// Source text between an opening bracket (already consumed at [start]) and
/// its matching closer, ignoring brackets inside strings and comments.
String _balancedArgs(String source, int start) {
  var depth = 1;
  var i = start;
  while (i < source.length && depth > 0) {
    final skipped = _skipDartCommentOrString(source, i);
    if (skipped > i) {
      i = skipped;
      continue;
    }
    final c = source[i];
    if ('([{'.contains(c)) depth++;
    if (')]}'.contains(c)) depth--;
    i++;
  }
  return source.substring(start, i - 1);
}

/// Top-level comma-separated items of a list literal opened at [start],
/// ignoring delimiters inside strings and comments.
List<String> _directListItems(String source, int start) {
  final items = <String>[];
  var depth = 1;
  var itemStart = start;
  var i = start;
  while (i < source.length) {
    final skipped = _skipDartCommentOrString(source, i);
    if (skipped > i) {
      i = skipped;
      continue;
    }
    final c = source[i];
    if ('([{'.contains(c)) {
      depth++;
    } else if (')]}'.contains(c)) {
      depth--;
      if (depth == 0) {
        items.add(source.substring(itemStart, i));
        break;
      }
    } else if (c == ',' && depth == 1) {
      items.add(source.substring(itemStart, i));
      itemStart = i + 1;
    }
    i++;
  }
  return items.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
}

bool _isSpacerItem(String item) {
  if (RegExp(r'^(?:const\s+)?SizedBox\(').hasMatch(item)) return true;
  final spread = RegExp(
    r'^(?:if\s*\([^\[]*\)\s*)?\.\.\.\s*\[',
  ).firstMatch(item);
  if (spread == null) return false;
  return _directListItems(item, spread.end).any(_isSpacerItem);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Wave B-1 UI static design-system contract', () {
    test(
      'features contain zero legacy native pickers, popup menus, ExpansionTiles, or eyebrows',
      () {
        final featuresDir = _resolveFeaturesDir();
        final legacyWidgetRe = RegExp(
          r'\b(?:DropdownButtonFormField|DropdownButton|PopupMenuButton|DropdownMenu|SimpleDialog|ExpansionTile)\b',
        );
        final eyebrowArgRe = RegExp(r'\beyebrow\s*:');
        final violations = <String>[];

        final dartFiles =
            featuresDir
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        expect(dartFiles, isNotEmpty);

        for (final file in dartFiles) {
          final lines = file.readAsLinesSync();
          for (var i = 0; i < lines.length; i++) {
            final trimmed = lines[i].trimLeft();
            if (trimmed.startsWith('//')) continue;
            if (legacyWidgetRe.hasMatch(trimmed)) {
              violations.add('${file.path}:${i + 1} legacy widget: $trimmed');
            }
            if (eyebrowArgRe.hasMatch(trimmed)) {
              violations.add(
                '${file.path}:${i + 1} eyebrow regression: $trimmed',
              );
            }
          }
        }

        expect(
          violations,
          isEmpty,
          reason:
              'UI design-system static contract violated:\n'
              '${violations.join('\n')}',
        );
      },
    );

    test(
      'app and pages route snackbars through the shared feedback entries',
      () {
        final libDir = _resolveLibDir();
        final violations = <String>[];
        for (final file in _dartFiles(libDir)) {
          final norm = file.path.replaceAll('\\', '/');
          if (norm.endsWith('lib/src/app/transient_feedback.dart')) continue;
          final lines = file.readAsLinesSync();
          for (var i = 0; i < lines.length; i++) {
            final trimmed = lines[i].trimLeft();
            if (trimmed.startsWith('//')) continue;
            if (trimmed.contains('showSnackBar(')) {
              violations.add('${file.path}:${i + 1}: $trimmed');
            }
          }
        }
        expect(
          violations,
          isEmpty,
          reason:
              'Use showJournalMessage or TransientFeedbackController:\n'
              '${violations.join('\n')}',
        );
      },
    );

    test(
      'app and pages route modal bottom sheets through showJournalModalSheet',
      () {
        final libDir = _resolveLibDir();
        final violations = <String>[];
        for (final file in _dartFiles(libDir)) {
          final norm = file.path.replaceAll('\\', '/');
          if (norm.endsWith(
            'lib/src/features/widgets/journal_modal_sheet.dart',
          )) {
            continue;
          }
          violations.addAll(
            _findRawShowModalBottomSheetViolations(
              file.readAsStringSync(),
              file.path,
            ),
          );
        }
        expect(
          violations,
          isEmpty,
          reason:
              'Use showJournalModalSheet instead of raw showModalBottomSheet:\n'
              '${violations.join('\n')}',
        );
      },
    );

    test(
      'modal bottom sheet detector catches bypasses and ignores comments and strings',
      () {
        const multilineCall = '''
Future<void> open(BuildContext context) {
  return showModalBottomSheet
      (
    context: context,
    builder: (_) => const SizedBox(),
  );
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(multilineCall, 'a.dart'),
          hasLength(1),
        );

        const nestedGenericsCall = '''
Future<void> open(BuildContext context) {
  return showModalBottomSheet<List<Map<String, int>>>(
    context: context,
    builder: (_) => const SizedBox(),
  );
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(nestedGenericsCall, 'b.dart'),
          hasLength(1),
        );

        const blockCommentCall = '''
Future<void> open(BuildContext context) {
  return showModalBottomSheet/* ok */(
    context: context,
    builder: (_) => const SizedBox(),
  );
}
Future<void> open2(BuildContext context) {
  return showModalBottomSheet /* a */ <List<int>> /* b */ (
    context: context,
    builder: (_) => const SizedBox(),
  );
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(blockCommentCall, 'c.dart'),
          hasLength(2),
        );

        const safeSamples = r"""
// showModalBottomSheet(context: context, builder: (_) => const SizedBox());
/*
  showModalBottomSheet(context: context, builder: (_) => const SizedBox());
  /* nested comment showModalBottomSheet<List<int>>( */
  showModalBottomSheet/* still inside outer comment */(
*/
const a = 'showModalBottomSheet(';
const b = "showModalBottomSheet<int>(";
const c = 'escaped \' showModalBottomSheet(';
const d = 'trailing \\';
const e = r'raw showModalBottomSheet(';
const f = r"raw showModalBottomSheet<List<int>>(";
const h = '''
triple single showModalBottomSheet(
''';
""";
        const safeTripleDouble = r'''
const g = """
triple double showModalBottomSheet(
""";
''';
        expect(
          _findRawShowModalBottomSheetViolations(safeSamples, 'safe.dart'),
          isEmpty,
        );
        expect(
          _findRawShowModalBottomSheetViolations(
            safeTripleDouble,
            'safe_double.dart',
          ),
          isEmpty,
        );
      },
    );

    test(
      'modal bottom sheet detector handles Dart string interpolation recursively',
      () {
        const interpolatedCall = r'''
String render(BuildContext context, WidgetBuilder build) {
  return '${showModalBottomSheet(context: context, builder: build)}';
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(
            interpolatedCall,
            'interp_call.dart',
          ),
          hasLength(1),
        );

        const interpolatedSafeStringArg = r'''
String render() {
  return '${wrap('showModalBottomSheet(')}';
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(
            interpolatedSafeStringArg,
            'interp_safe.dart',
          ),
          isEmpty,
        );

        const nestedInterpolatedCall = r'''
String render(BuildContext context, WidgetBuilder build) {
  return '${'${showModalBottomSheet(context: context, builder: build)}'}';
}
''';
        expect(
          _findRawShowModalBottomSheetViolations(
            nestedInterpolatedCall,
            'interp_nested.dart',
          ),
          hasLength(1),
        );
      },
    );

    test('JournalGroupedCard children never include bare spacers', () {
      // The card inserts a divider between direct children, so a SizedBox
      // spacer there draws stray rules; free-form content goes in one Column.
      final featuresDir = _resolveFeaturesDir();
      final violations = <String>[];
      for (final file in _dartFiles(featuresDir)) {
        final source = file.readAsStringSync();
        for (final call in RegExp(r'JournalGroupedCard\(').allMatches(source)) {
          final args = _balancedArgs(source, call.end);
          final children = RegExp(
            r'\bchildren:\s*(?:const\s*)?\[',
          ).firstMatch(args);
          if (children == null) continue;
          final items = _directListItems(args, children.end);
          if (items.any(_isSpacerItem)) {
            final line = '\n'
                .allMatches(source.substring(0, call.start))
                .length;
            violations.add('${file.path}:${line + 1}');
          }
        }
      }
      expect(
        violations,
        isEmpty,
        reason:
            'Wrap free-form card content in a single Column:\n'
            '${violations.join('\n')}',
      );
    });

    test(
      'grouped card parser ignores brackets inside strings and comments',
      () {
        const sample = '''
JournalGroupedCard(
  title: '含右括号)与]的标题', // comment with ) and ]
  children: [
    /* block comment ) ] */
    const Text('正常内容 (示例)'),
    const SizedBox(height: 8),
  ],
)
''';
        final match = RegExp(r'JournalGroupedCard\(').firstMatch(sample)!;
        final args = _balancedArgs(sample, match.end);
        final children = RegExp(
          r'\bchildren:\s*(?:const\s*)?\[',
        ).firstMatch(args);
        expect(children, isNotNull);
        final items = _directListItems(args, children!.end);
        expect(items.any(_isSpacerItem), isTrue);
      },
    );

    test('light and dark themes expose distinct Journal tokens and WenKai', () {
      final light = StudyAssistantTheme.light.extension<JournalPalette>();
      final dark = StudyAssistantTheme.dark.extension<JournalPalette>();
      expect(light, isNotNull);
      expect(dark, isNotNull);
      expect(light!.paper, isNot(equals(dark!.paper)));
      expect(light.sheet, isNot(equals(dark.sheet)));
      expect(light.ink, isNot(equals(dark.ink)));
      expect(light.berryBorder, const Color(0xFFEFC8BE));
      expect(dark.berryBorder, const Color(0xFF6B3D32));
      expect(StudyAssistantTheme.light.colorScheme.error, light.berry);
      expect(StudyAssistantTheme.dark.colorScheme.error, dark.berry);
      expect(Journal.titleFamily, 'LXGW WenKai Screen');
      expect(Journal.bodyFamily, 'LXGW WenKai Screen');
      expect(
        StudyAssistantTheme.light.textTheme.bodyMedium?.fontFamily,
        Journal.bodyFamily,
      );
      expect(
        StudyAssistantTheme.dark.textTheme.bodyMedium?.fontFamily,
        Journal.bodyFamily,
      );
    });
  });

  group('Wave B-1 dual-theme smoke rendering', () {
    final fixedNow = DateTime(2026, 11, 22, 10, 0);

    for (final mode in <({String name, ThemeData theme})>[
      (name: 'light', theme: StudyAssistantTheme.light),
      (name: 'dark', theme: StudyAssistantTheme.dark),
    ]) {
      testWidgets(
        'primary tabs and AppShell render cleanly in ${mode.name} theme',
        (tester) async {
          await initializeDateFormatting('zh_CN');
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final store = await _seededStore(fixedNow);
          addTearDown(store.dispose);
          final expectedJournal = mode.theme.extension<JournalPalette>()!;

          final pages = <({String title, Widget child})>[
            (title: '课业手记', child: AssignmentListScreen(clock: () => fixedNow)),
            (title: '课业日历', child: CalendarScreen(clock: () => fixedNow)),
            (title: '课业统计', child: StatsScreen(clock: () => fixedNow)),
            (title: '我的手记', child: const ProfileScreen()),
          ];

          for (final page in pages) {
            await tester.pumpWidget(
              JournalScope(
                data: store,
                child: MaterialApp(
                  theme: mode.theme,
                  home: Scaffold(body: page.child),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: '${page.title} threw in ${mode.name}',
            );
            expect(
              find.text(page.title),
              findsOneWidget,
              reason: '${page.title} missing in ${mode.name}',
            );
            final ctx = tester.element(find.text(page.title));
            expect(
              Journal.of(ctx).paper,
              expectedJournal.paper,
              reason: '${page.title} paper token mismatch in ${mode.name}',
            );
          }

          final router = GoRouter(
            initialLocation: '/assignments',
            routes: [
              ShellRoute(
                builder: (_, __, child) => AppShell(scope: store, child: child),
                routes: [
                  GoRoute(
                    path: '/assignments',
                    builder: (_, __) =>
                        AssignmentListScreen(clock: () => fixedNow),
                  ),
                ],
              ),
            ],
          );
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: mode.theme,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'AppShell threw in ${mode.name}',
          );
          for (final tab in ['首页', '日历', '统计', '我的']) {
            expect(
              find.text(tab),
              findsOneWidget,
              reason: 'Floating nav tab $tab missing in ${mode.name}',
            );
          }
        },
      );
    }
  });

  group('M3 · JournalPalette.subtle, modal sheet, and context menu', () {
    double contrastRatio(Color fg, Color bg) {
      final l1 = fg.computeLuminance();
      final l2 = bg.computeLuminance();
      return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
    }

    test('JournalPalette.subtle meets WCAG AA across paper/sheet/parchment', () {
      expect(Journal.muted, const Color(0xFF45403B));
      expect(Journal.entryTitle.fontSize, 15.5);
      expect(Journal.entryTitle.height, 1.36);
      expect(Journal.entryTitle.fontWeight, FontWeight.w500);
      expect(Journal.display.fontSize, 30);
      expect(Journal.display.fontWeight, FontWeight.w600);
      expect(Journal.tabTitleMaxScale, 1.40);

      final light = StudyAssistantTheme.light.extension<JournalPalette>()!;
      final dark = StudyAssistantTheme.dark.extension<JournalPalette>()!;
      expect(light.subtle, const Color(0xFF6E685F));
      expect(dark.subtle, const Color(0xFF9E988E));

      for (final p in [light, dark]) {
        expect(contrastRatio(p.subtle, p.paper), greaterThanOrEqualTo(4.5));
        expect(contrastRatio(p.subtle, p.sheet), greaterThanOrEqualTo(4.5));
        expect(contrastRatio(p.subtle, p.parchment), greaterThanOrEqualTo(4.5));
        expect(
          contrastRatio(p.controlBorder, p.sheet),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(p.controlBorderOnWell, p.parchment),
          greaterThanOrEqualTo(3.0),
        );
      }

      // M3E 5-tier Surface Container hierarchy & unified TextTheme (`UI-132`, `UI-135`)
      for (final theme in [
        StudyAssistantTheme.light,
        StudyAssistantTheme.dark,
      ]) {
        final cs = theme.colorScheme;
        expect(cs.surfaceTint, Colors.transparent);
        expect({
          cs.surfaceContainerLowest,
          cs.surfaceContainerLow,
          cs.surfaceContainer,
          cs.surfaceContainerHigh,
          cs.surfaceContainerHighest,
        }, hasLength(5));
        expect(
          theme.textTheme.displayLarge?.fontSize,
          Journal.heroNumber.fontSize,
        );
        expect(
          theme.textTheme.headlineLarge?.fontSize,
          Journal.tabTitle.fontSize,
        );
      }

      final copied = light.copyWith(subtle: const Color(0xFF445566));
      expect(copied.subtle, const Color(0xFF445566));
      expect(copied, isNot(equals(light)));
      expect(copied.hashCode, isNot(equals(light.hashCode)));
      expect(light.copyWith(), equals(light));
      expect(light.copyWith().hashCode, equals(light.hashCode));

      final mid = light.lerp(dark, 0.5);
      expect(mid.subtle, Color.lerp(light.subtle, dark.subtle, 0.5));
    });

    testWidgets(
      'modalSheetAnimationStyle uses 180ms easeOut dismiss and honors reduced motion',
      (tester) async {
        late AnimationStyle normalStyle;
        late AnimationStyle reducedStyle;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: false),
            child: Builder(
              builder: (context) {
                normalStyle = JournalMotion.modalSheetAnimationStyle(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (context) {
                reducedStyle = JournalMotion.modalSheetAnimationStyle(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        expect(normalStyle.duration, const Duration(milliseconds: 280));
        expect(normalStyle.reverseDuration, const Duration(milliseconds: 180));
        expect(normalStyle.curve, JournalMotion.criticalCurve);
        expect(normalStyle.reverseCurve, JournalMotion.easeOut);
        expect(reducedStyle, AnimationStyle.noAnimation);
      },
    );

    testWidgets(
      'showJournalModalSheet injects animation style without forcing transparent surface',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    showJournalModalSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 120,
                        child: Center(child: Text('共享弹窗内容')),
                      ),
                    );
                  },
                  child: const Text('打开弹窗'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开弹窗'));
        await tester.pumpAndSettle();

        expect(find.text('共享弹窗内容'), findsOneWidget);
        final route =
            ModalRoute.of(tester.element(find.text('共享弹窗内容')))
                as ModalBottomSheetRoute<void>;
        expect(
          route.sheetAnimationStyle?.reverseDuration,
          const Duration(milliseconds: 180),
        );
        expect(route.sheetAnimationStyle?.reverseCurve, JournalMotion.easeOut);
        final bottomSheet = tester.widget<BottomSheet>(
          find.byType(BottomSheet),
        );
        expect(
          bottomSheet.backgroundColor,
          StudyAssistantTheme.light.extension<JournalPalette>()!.sheetElevated,
        );
        expect(bottomSheet.backgroundColor, isNot(Colors.transparent));
      },
    );

    testWidgets(
      'JournalContextMenuAction.selected highlights with accent and keeps destructive priority',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () {
                      showJournalContextMenu(
                        context: context,
                        anchorRect: const Rect.fromLTWH(40, 80, 140, 40),
                        useSelectionFeedback: true,
                        actions: [
                          JournalContextMenuAction(
                            label: '当前排序',
                            icon: Icons.schedule_rounded,
                            selected: true,
                            onSelected: () {},
                          ),
                          JournalContextMenuAction(
                            label: '危险操作',
                            icon: Icons.delete_outline_rounded,
                            destructive: true,
                            selected: true,
                            onSelected: () {},
                          ),
                        ],
                      );
                    },
                    child: const Text('打开菜单'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('打开菜单'));
          await tester.pumpAndSettle();

          final light = StudyAssistantTheme.light.extension<JournalPalette>()!;
          final selectedText = tester.widget<Text>(find.text('当前排序'));
          expect(selectedText.style?.color, light.accent);
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          final checkIcon = tester.widget<Icon>(
            find.byIcon(Icons.check_rounded),
          );
          expect(checkIcon.color, light.accent);
          final selectedSemantics = tester
              .getSemantics(find.text('当前排序'))
              .getSemanticsData();
          expect(selectedSemantics.flagsCollection.isSelected, Tristate.isTrue);

          final destructiveText = tester.widget<Text>(find.text('危险操作'));
          expect(destructiveText.style?.color, light.berry);
          final destructiveSemantics = tester
              .getSemantics(find.text('危险操作'))
              .getSemanticsData();
          expect(
            destructiveSemantics.flagsCollection.isSelected,
            isNot(Tristate.isTrue),
          );
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'UI-006/UI-048/UI-131/UI-137 foundation widgets and large-text thresholds hold',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          expect(JournalRadius.xs, 6.0);
          expect(JournalRadius.sm, 10.0);
          expect(JournalRadius.md, 14.0);
          expect(JournalRadius.lg, 18.0);
          expect(JournalRadius.xl, 24.0);
          expect(JournalRadius.full, 999.0);

          await tester.pumpWidget(
            MaterialApp(
              theme: StudyAssistantTheme.light,
              home: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: Builder(
                  builder: (context) {
                    expect(JournalLayout.isLargeText(context), isTrue);
                    return JournalSubpageScaffold(
                      title: '基础组件检查',
                      body: SingleChildScrollView(
                        child: Column(
                          children: [
                            const JournalHeading(
                              '分组标题',
                              trailing: Icon(Icons.tune),
                            ),
                            const JournalPrimaryButton(
                              label: '提交中按钮',
                              loading: true,
                              onPressed: null,
                            ),
                            JournalPillButton(
                              label: '筛选胶囊',
                              active: true,
                              onPressed: () {},
                            ),
                            JournalSegmentedControl<int>(
                              options: const [
                                JournalSegmentOption(value: 0, label: '全部'),
                                JournalSegmentOption(value: 1, label: '近期'),
                              ],
                              selected: 0,
                              onChanged: (_) {},
                            ),
                            const JournalFeatureCard(
                              icon: Icons.school_rounded,
                              title: '校园服务预留卡',
                              subtitle: 'CSUST 模块扩展位',
                              badge: '预留',
                            ),
                            const JournalEmptyState(
                              icon: Icons.inbox_outlined,
                              title: '暂无记录',
                            ),
                            const CourseworkStatusPill(label: '进行中'),
                          ],
                        ),
                      ),
                      bottomNavigationBar: JournalFloatingNavBar(
                        selectedIndex: 0,
                        onSelected: (_) {},
                      ),
                    );
                  },
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.takeException(), isNull);
          expect(find.bySemanticsLabel('提交中按钮，处理中'), findsOneWidget);
          expect(find.bySemanticsLabel('首页，第 1 项，共 4 项'), findsOneWidget);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'UI-007/UI-120/UI-065 floating bar drops BackdropFilter, snaps on reduced motion, and course sort puts overdue last per course',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: false),
              child: Scaffold(
                bottomNavigationBar: JournalFloatingNavBar(
                  selectedIndex: 0,
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        );
        expect(
          find.descendant(
            of: find.byType(JournalFloatingNavBar),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );

        // UI-120: toggling disableAnimations via MediaQuery snaps cleanly.
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(
                bottomNavigationBar: JournalFloatingNavBar(
                  selectedIndex: 1,
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        // UI-065: course sort pushes overdue rows after active rows within the same course,
        // and trailing non-overdue sections drop the bottom-tier badge suffix.
        final now = DateTime.utc(2026, 11, 16, 4);
        final store = await _seededStore(now);
        addTearDown(store.dispose);
        final aOverdue = Assignment(
          id: 'cx:work:1:2:a-over',
          courseName: 'A课程',
          title: '逾期任务',
          deadlineAt: now.subtract(const Duration(days: 1)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final aActive = Assignment(
          id: 'cx:work:1:2:a-active',
          courseName: 'A课程',
          title: '未逾期任务',
          deadlineAt: now.add(const Duration(days: 2)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final bActive = Assignment(
          id: 'cx:work:2:2:b-active',
          courseName: 'B课程',
          title: '后续课程任务',
          deadlineAt: now.add(const Duration(days: 3)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final sortedQuery = AssignmentQuery.sortHome(
          [aOverdue, aActive, bActive],
          HomeSortOrder.courseName,
          now: now,
        );
        expect(sortedQuery.map((a) => a.id), [
          'cx:work:1:2:a-active',
          'cx:work:1:2:a-over',
          'cx:work:2:2:b-active',
        ]);
        final merged = HomeManualTimeline.mergeAndSort(
          assignments: [aOverdue, aActive, bActive],
          manualEntries: const [],
          order: HomeSortOrder.courseName,
          now: now,
        );
        expect(merged.map((e) => e.itemId), [
          'cx:work:1:2:a-active',
          'cx:work:1:2:a-over',
          'cx:work:2:2:b-active',
        ]);
        final sections = buildHomeTimelineSections(
          list: merged,
          now: now,
          home: store.home,
          recovery: false,
          coursework: const LocalCourseworkState.empty(),
          examSources: const [],
          displayIndex: null,
        );
        final overdueSection = sections.firstWhere(
          (s) => s.tone == HomeDayHeadingTone.overdue,
        );
        expect(overdueSection.badge, '已逾期');
      },
    );

    test(
      'UI-038/UI-133/UI-128 guard: zero hardcoded features colors/fontSizes, unified rounded icons, and >=3:1 buddy contrast',
      () {
        final featuresDir = Directory('lib/src/features');
        final srcDir = Directory('lib/src');
        expect(featuresDir.existsSync(), isTrue);

        final colorHits = <String>[];
        final fontSizeHits = <String>[];
        final outlinedHits = <String>[];
        final chevronHits = <String>[];

        final colorRe = RegExp(r'\bColor\(0x');
        final fontSizeRe = RegExp(r'\bfontSize\s*:');
        final outlinedRe = RegExp(
          r'\bIcons\.(?!push_pin_outlined\b)[a-z0-9_]+_outlined\b',
        );
        final chevronRe = RegExp(r'\bIcons\.chevron_right\b(?!_rounded)');

        for (final entity in srcDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final rel = entity.path.replaceAll('\\', '/');
          final inFeatures = rel.contains('lib/src/features/');
          final lines = entity.readAsLinesSync();
          for (var i = 0; i < lines.length; i++) {
            final line = lines[i];
            if (inFeatures) {
              if (colorRe.hasMatch(line)) colorHits.add('$rel:${i + 1}');
              if (fontSizeRe.hasMatch(line)) fontSizeHits.add('$rel:${i + 1}');
            }
            if (outlinedRe.hasMatch(line)) outlinedHits.add('$rel:${i + 1}');
            if (chevronRe.hasMatch(line)) chevronHits.add('$rel:${i + 1}');
          }
        }

        expect(colorHits, isEmpty, reason: 'Hardcoded Color(0x in features/');
        expect(
          fontSizeHits,
          isEmpty,
          reason: 'Hardcoded fontSize: in features/',
        );
        expect(
          outlinedHits,
          isEmpty,
          reason: 'Non-pin *_outlined icons in lib/src/',
        );
        expect(
          chevronHits,
          isEmpty,
          reason: 'Non-rounded chevron_right in lib/src/',
        );

        // UI-128: Light-mode pixel buddy body contrast against paper >= 3.0:1.
        double contrast(Color a, Color b) {
          final la = a.computeLuminance();
          final lb = b.computeLuminance();
          final hi = math.max(la, lb);
          final lo = math.min(la, lb);
          return (hi + 0.05) / (lo + 0.05);
        }

        expect(
          contrast(JournalPalette.light.buddyBody, JournalPalette.light.paper),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrast(JournalPalette.dark.buddyBody, JournalPalette.dark.paper),
          greaterThanOrEqualTo(3.0),
        );
        final mid = JournalPalette.light.lerp(JournalPalette.dark, 0.5);
        expect(mid.buddyBody, isNot(JournalPalette.light.buddyBody));
        expect(mid.buddyBody, isNot(JournalPalette.dark.buddyBody));
      },
    );

    test(
      'Font-role guard (#128): zero new bare TextStyle( in features/ outside legacy allowlist',
      () {
        final bareTextStyleRe = RegExp(r'\bTextStyle\s*\(');
        int countBareTextStyle(String source) {
          final code = source.replaceAllMapped(
            _uiScaleStripRe,
            (m) => m.group(0)!.startsWith('//') || m.group(0)!.startsWith('/*')
                ? ''
                : '""',
          );
          return bareTextStyleRe.allMatches(code).length;
        }

        // Self-check: comments/strings ignored, bare TextStyle( caught, role copyWith allowed.
        expect(
          countBareTextStyle(
            '// const TextStyle(color: Colors.red)\n'
            "const doc = 'TextStyle(color: Colors.red)';\n"
            'final ok = journal.body.copyWith(color: journal.berry);\n'
            'final bad = TextStyle(color: journal.berry);\n',
          ),
          1,
        );

        const allowedBareTextStyleByFile = <String, int>{
          'lib/src/features/personal_work_screen.dart': 1,
          'lib/src/features/widgets/data_recovery_warning.dart': 1,
        };

        final regressions = <String>[];
        var total = 0;
        for (final file in _dartFiles(Directory('lib/src/features'))) {
          final rel = file.path.replaceAll('\\', '/');
          final actual = countBareTextStyle(file.readAsStringSync());
          total += actual;
          final allowed = allowedBareTextStyleByFile[rel] ?? 0;
          if (actual > allowed) {
            regressions.add('$rel: actual=$actual > allowed=$allowed');
          }
        }
        expect(
          regressions,
          isEmpty,
          reason:
              'Avoid bare TextStyle(...) in lib/src/features/ (#128); derive '
              'from Journal.of(context).<role>.copyWith(...) so font choice '
              'and role metrics stay unified:\n${regressions.join('\n')}',
        );
        expect(total, lessThanOrEqualTo(2));
      },
    );

    test(
      'Semantics(excludeSemantics: true) wrapping interactive controls always binds onTap',
      () {
        final srcDir = Directory('lib/src');
        final violations = <String>[];
        final semRe = RegExp(r'\bSemantics\(');
        final interactiveRe = RegExp(r'\b(?:onTap|onPressed|onChanged)\s*:');

        for (final file in _dartFiles(srcDir)) {
          final source = file.readAsStringSync();
          for (final match in semRe.allMatches(source)) {
            final args = _balancedArgs(source, match.end);
            final childIdx = args.indexOf('child:');
            if (childIdx < 0) continue;
            final head = args.substring(0, childIdx);
            final child = args.substring(childIdx);
            if (!head.contains('excludeSemantics: true')) continue;
            if (head.contains('enabled: false')) continue;
            if (head.contains('onTap:')) continue;
            if (interactiveRe.hasMatch(child)) {
              final line =
                  '\n'.allMatches(source.substring(0, match.start)).length + 1;
              violations.add('${file.path.replaceAll('\\', '/')}:$line');
            }
          }
        }
        expect(
          violations,
          isEmpty,
          reason:
              'Semantics(excludeSemantics: true) hides child tap action; '
              'bind onTap on outer Semantics:\n${violations.join('\n')}',
        );
      },
    );

    testWidgets(
      'SemanticsAction.tap activates floating header actions and expansion chevron',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var backCount = 0;
          var pinCount = 0;
          var disabledCount = 0;
          var expandedState = false;

          await tester.pumpWidget(
            MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(
                body: Column(
                  children: [
                    JournalFloatingBackButton(
                      tooltip: '返回列表',
                      onPressed: () => backCount++,
                    ),
                    JournalFloatingActionCapsule(
                      label: '置顶作业',
                      icon: Icons.push_pin_rounded,
                      onPressed: () => pinCount++,
                    ),
                    JournalFloatingActionCapsule(
                      label: '禁用动作',
                      icon: Icons.edit_rounded,
                      enabled: false,
                      onPressed: () => disabledCount++,
                    ),
                    StatefulBuilder(
                      builder: (context, setInner) => JournalExpansionTile(
                        title: const Text('可折叠区块'),
                        trailing: const Text('附属'),
                        initiallyExpanded: expandedState,
                        onExpansionChanged: (v) =>
                            setInner(() => expandedState = v),
                        children: const [Text('内容区')],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final backNode = tester.getSemantics(find.bySemanticsLabel('返回列表'));
          expect(
            backNode.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          tester.semantics.tap(find.semantics.byLabel('返回列表'));
          await tester.pump();
          expect(backCount, 1);

          final pinNode = tester.getSemantics(find.bySemanticsLabel('置顶作业'));
          expect(
            pinNode.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          tester.semantics.tap(find.semantics.byLabel('置顶作业'));
          await tester.pump();
          expect(pinCount, 1);

          final disabledNode = tester.getSemantics(
            find.bySemanticsLabel('禁用动作'),
          );
          expect(
            disabledNode.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
          );
          expect(disabledCount, 0);

          final chevronNode = tester.getSemantics(find.bySemanticsLabel('展开'));
          expect(
            chevronNode.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          tester.semantics.tap(find.semantics.byLabel('展开'));
          await tester.pumpAndSettle();
          expect(expandedState, isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    test(
      'UI-032 guard: attachment gallery has zero build-time existsSync and sets cacheWidth',
      () {
        final gallerySource = File(
          'lib/src/features/widgets/manual_attachment_gallery.dart',
        ).readAsStringSync();
        expect(gallerySource.contains('existsSync('), isFalse);
        expect(
          'cacheWidth:'.allMatches(gallerySource).length,
          greaterThanOrEqualTo(2),
        );
      },
    );

    testWidgets(
      'UI-012 guard: long home timeline virtualizes off-screen AssignmentCards lazily',
      (tester) async {
        await initializeDateFormatting('zh_CN');
        SharedPreferences.setMockInitialValues({
          'auto_sync_interval_minutes': 0,
        });
        FlutterSecureStorage.setMockInitialValues({});
        final now = DateTime.utc(2026, 11, 20, 4);
        final (:controllers, :repository) = assembleLocalJournalControllers(
          sessionStore: _Session(),
          notificationService: _Notifications(),
          widgetSnapshotService: _Snapshot(),
        );
        addTearDown(controllers.dispose);
        await controllers.restoreSession();
        final sixty = [
          for (var i = 0; i < 60; i++)
            Assignment(
              id: 'cx:work:1:2:virt-$i',
              courseName: '数据结构',
              title: '虚拟化测试任务 #$i',
              deadlineAt: now.add(Duration(hours: 2 + i % 6)),
              deadlineTrusted: true,
              requirementsText: '',
              status: 'pending',
              lastSyncedAt: now,
            ),
        ];
        await repository.mergeAndSave(sixty);
        await controllers.restoreSession();

        tester.view.physicalSize = const Size(412, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          JournalScope(
            data: controllers,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: AssignmentListScreen(clock: () => now),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final mountedCards = find.byType(AssignmentCard).evaluate().length;
        expect(mountedCards, greaterThan(0));
        expect(mountedCards, lessThan(25));
      },
    );

    test(
      'P1 UI scale guard: JournalSpacing/JournalRadii/JournalDurations tokens and non-increasing literal ratchets',
      () {
        expect(JournalSpacing.xxs, 2.0);
        expect(JournalSpacing.xs, 4.0);
        expect(JournalSpacing.sm, 8.0);
        expect(JournalSpacing.md, 12.0);
        expect(JournalSpacing.lg, 16.0);
        expect(JournalSpacing.xl, 20.0);
        expect(JournalSpacing.xxl, 24.0);
        expect(JournalSpacing.section, 32.0);

        expect(JournalRadii.xs, JournalRadius.xs);
        expect(JournalRadii.sm, JournalRadius.sm);
        expect(JournalRadii.md, JournalRadius.md);
        expect(JournalRadii.lg, JournalRadius.lg);
        expect(JournalRadii.xl, JournalRadius.xl);
        expect(JournalRadii.full, JournalRadius.full);
        expect(JournalRadii.pill, JournalRadii.full);
        expect(JournalRadii.mdBorder, JournalRadius.mdBorder);

        expect(JournalDurations.fast, const Duration(milliseconds: 120));
        expect(JournalDurations.normal, const Duration(milliseconds: 180));
        expect(JournalDurations.medium, const Duration(milliseconds: 220));
        expect(JournalDurations.sheetEnter, const Duration(milliseconds: 280));
        expect(JournalDurations.slow, const Duration(milliseconds: 360));

        // Counterexample assertions ensuring the scanner catches tricky forms.
        expect(
          _countUiScaleLiterals(
            'final x = EdgeInsets.only(left: 8, bottom: foo());',
          ),
          (spacing: 1, radius: 0, duration: 0),
        );
        expect(
          _countUiScaleLiterals('const x = SizedBox(width: 8, height: 12);'),
          (spacing: 2, radius: 0, duration: 0),
        );
        expect(
          _countUiScaleLiterals(
            'const x = SizedBox(width: 18, height: 18, child: Icon(Icons.add));',
          ),
          (spacing: 0, radius: 0, duration: 0),
        );
        expect(_countUiScaleLiterals('const r = Radius.circular(.5);'), (
          spacing: 0,
          radius: 1,
          duration: 0,
        ));
        expect(
          _countUiScaleLiterals('const d = Duration(milliseconds: 1_000);'),
          (spacing: 0, radius: 0, duration: 1),
        );
        expect(
          _countUiScaleLiterals(
            'const p = EdgeInsetsDirectional.only(start: 16, end: 12);',
          ),
          (spacing: 2, radius: 0, duration: 0),
        );

        var spacingLiterals = 0;
        var radiusLiterals = 0;
        var durationLiterals = 0;

        for (final dir in <Directory>[
          Directory('lib/src/app'),
          Directory('lib/src/features'),
        ]) {
          for (final file in _dartFiles(dir)) {
            final normalized = file.path.replaceAll('\\', '/');
            if (normalized.endsWith('/journal_tokens.dart')) continue;
            final counts = _countUiScaleLiterals(file.readAsStringSync());
            spacingLiterals += counts.spacing;
            radiusLiterals += counts.radius;
            durationLiterals += counts.duration;
          }
        }

        // Ratchet ceilings (recomputed with balanced-paren + EdgeInsetsDirectional
        // scanner; non-increasing).
        expect(
          spacingLiterals,
          lessThanOrEqualTo(528),
          reason:
              'Raw EdgeInsets/SizedBox spacing literals regressed above '
              'ratchet ceiling (use JournalSpacing.* tokens)',
        );
        expect(
          radiusLiterals,
          lessThanOrEqualTo(57),
          reason:
              'Raw BorderRadius/Radius.circular literals regressed above '
              'ratchet ceiling (use JournalRadii.* tokens)',
        );
        expect(
          durationLiterals,
          lessThanOrEqualTo(57),
          reason:
              'Raw Duration(milliseconds:) literals regressed above '
              'ratchet ceiling (use JournalDurations.* tokens)',
        );
      },
    );
  });
}

final RegExp _uiScaleStripRe = RegExp(
  r"r?'''[\s\S]*?'''|"
  r'r?"""[\s\S]*?"""|'
  r"r?'(?:\\.|[^'\\\n])*'|"
  r'r?"(?:\\.|[^"\\\n])*"|'
  r'//[^\n]*|'
  r'/\*[\s\S]*?\*/',
);
const String _uiScaleNumLit =
    r'(?:(?:\d[\d_]*(?:\.(?:\d[\d_]*)?)?)|(?:\.\d[\d_]*))';
const String _uiScaleIntLit = r'\d[\d_]*';
final RegExp _uiScaleCallStartRe = RegExp(
  r'\b(?:EdgeInsets(?:Directional)?\.(all|symmetric|only|fromLTRB|fromSTEB)'
  r'|SizedBox|(?:BorderRadius|Radius)\.circular|Duration)\s*\(',
);
final RegExp _uiScaleAllNumRe = RegExp('^$_uiScaleNumLit\$');
final RegExp _uiScaleNamedSpacingRe = RegExp(
  '^(?:horizontal|vertical|left|top|right|bottom|start|end)\\s*:\\s*$_uiScaleNumLit\$',
);
final RegExp _uiScaleSizedDimRe = RegExp(
  '^(?:width|height)\\s*:\\s*$_uiScaleNumLit\$',
);
final RegExp _uiScaleSizedChildRe = RegExp(r'^child\s*:');
final RegExp _uiScaleRadiusValRe = RegExp('^$_uiScaleNumLit\$');
final RegExp _uiScaleDurationMsRe = RegExp(
  '^milliseconds\\s*:\\s*$_uiScaleIntLit\$',
);

List<String> _splitTopLevelCallArgs(String argsStr) {
  final parts = <String>[];
  final cur = StringBuffer();
  var paren = 0;
  var bracket = 0;
  var brace = 0;
  for (var i = 0; i < argsStr.length; i++) {
    final ch = argsStr[i];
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
      final item = cur.toString().trim();
      if (item.isNotEmpty) parts.add(item);
      cur.clear();
      continue;
    }
    cur.write(ch);
  }
  final tail = cur.toString().trim();
  if (tail.isNotEmpty) parts.add(tail);
  return parts;
}

({int spacing, int radius, int duration}) _countUiScaleLiterals(String source) {
  final code = source.replaceAllMapped(
    _uiScaleStripRe,
    (m) => m.group(0)!.startsWith('//') || m.group(0)!.startsWith('/*')
        ? ''
        : '""',
  );
  var spacing = 0;
  var radius = 0;
  var duration = 0;
  for (final match in _uiScaleCallStartRe.allMatches(code)) {
    final openIdx = match.end - 1;
    var depth = 1;
    var i = openIdx + 1;
    while (i < code.length && depth > 0) {
      final ch = code[i];
      if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
      }
      i++;
    }
    if (depth != 0) continue;
    final head = match.group(0)!;
    final args = _splitTopLevelCallArgs(code.substring(openIdx + 1, i - 1));
    if (head.startsWith('EdgeInsets')) {
      final kind = match.group(1)!;
      if (kind == 'all') {
        if (args.length == 1 && _uiScaleAllNumRe.hasMatch(args[0])) {
          spacing++;
        }
      } else if (kind == 'symmetric' || kind == 'only') {
        for (final arg in args) {
          if (_uiScaleNamedSpacingRe.hasMatch(arg)) spacing++;
        }
      } else if (kind == 'fromLTRB' || kind == 'fromSTEB') {
        for (final arg in args) {
          if (_uiScaleAllNumRe.hasMatch(arg)) spacing++;
        }
      }
    } else if (head.startsWith('SizedBox')) {
      if (!args.any(_uiScaleSizedChildRe.hasMatch)) {
        for (final arg in args) {
          if (_uiScaleSizedDimRe.hasMatch(arg)) spacing++;
        }
      }
    } else if (head.startsWith('BorderRadius.circular') ||
        head.startsWith('Radius.circular')) {
      if (args.length == 1 && _uiScaleRadiusValRe.hasMatch(args[0])) {
        radius++;
      }
    } else if (head.startsWith('Duration')) {
      for (final arg in args) {
        if (_uiScaleDurationMsRe.hasMatch(arg)) duration++;
      }
    }
  }
  return (spacing: spacing, radius: radius, duration: duration);
}
