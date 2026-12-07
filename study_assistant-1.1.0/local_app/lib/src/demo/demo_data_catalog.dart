import 'dart:convert';
import 'dart:typed_data';

import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../app/app_version.dart';

/// Deterministic offline scenario set shared by `DEMO_MODE=true`, golden page
/// baselines, and the debug component gallery.
enum DemoScenario {
  fullMixedTimeline,
  loggedOutOnboarding,
  partialSyncWithIssue,
  cloudSyncEnabledWithRecovery,
  componentTokensAndStates,
}

/// Pure data bundle describing one deterministic offline demo scenario.
///
/// Intentionally decoupled from `AssignmentStore` so callers in `main.dart` or
/// `test/support/` wire these payloads into the store without adding new
/// `assignment_store.dart` importers under `lib/src/demo/`.
class DemoScenarioData {
  const DemoScenarioData({
    required this.scenario,
    required this.clockNow,
    required this.authenticated,
    this.account,
    this.password,
    this.displayName,
    this.courses = const [],
    this.assignments = const [],
    this.pinnedIds = const {},
    this.notebook,
    this.notices,
    this.chapters,
    this.syncReport,
    this.lastSyncAt,
    this.reminderOffsetsMinutes = const [1440, 180, 30],
    this.showNotificationDetails = true,
    this.campusCredentials,
    this.campusStoragePayload,
    this.cloudSyncEnabled = false,
    this.cloudSyncMasterKey,
    this.cloudSyncMetadata,
    this.extraInitialPrefs = const {},
  });

  final DemoScenario scenario;
  final DateTime clockNow;
  final bool authenticated;
  final String? account;
  final String? password;
  final String? displayName;
  final List<CourseRef> courses;
  final List<Assignment> assignments;
  final Set<String> pinnedIds;
  final StudyNotebook? notebook;
  final CourseNoticeCollection? notices;
  final CourseChapterCatalog? chapters;
  final SyncReport? syncReport;
  final DateTime? lastSyncAt;
  final List<int> reminderOffsetsMinutes;
  final bool showNotificationDetails;
  final CampusCredentials? campusCredentials;
  final Map<String, Object?>? campusStoragePayload;
  final bool cloudSyncEnabled;
  final Uint8List? cloudSyncMasterKey;
  final CloudSyncMetadata? cloudSyncMetadata;
  final Map<String, Object> extraInitialPrefs;

  String? get accountHash =>
      account == null ? null : AccountIdentity.hash(account!);

  /// Builds the initial in-memory preferences map for this scenario.
  ///
  /// Always disables automatic polling (`auto_sync_interval_minutes: 0`) so
  /// offline demo runs and golden captures never schedule background refreshes.
  Map<String, Object> buildInitialPrefs({JournalThemeMode? themeModeOverride}) {
    final values = <String, Object>{
      StorageKeyRegistry.autoSyncIntervalMinutes: 0,
      StorageKeyRegistry.lastLaunchedAppVersionCodeV1: AppVersion.code,
      StorageKeyRegistry.backgroundCheckEnabledV1: false,
      StorageKeyRegistry.backgroundCheckIntervalMinutesV1:
          DaytimeCheckPolicy.defaultIntervalMinutes,
      StorageKeyRegistry.backgroundCheckLegacyMigrationV1: true,
      StorageKeyRegistry.notificationListenerEnabledV1: false,
      StorageKeyRegistry.newAssignmentReminderEnabledV1: true,
      StorageKeyRegistry.notificationDetailsV1: showNotificationDetails,
      StorageKeyRegistry.reminderOffsetsMinutes: [
        for (final offset in reminderOffsetsMinutes) offset.toString(),
      ],
      if (accountHash != null)
        StorageKeyRegistry.journalAccountOwner: accountHash!,
      if (notebook != null) StorageKeyRegistry.notebookV1: notebook!.encode(),
      if (syncReport != null)
        StorageKeyRegistry.syncReportV1: jsonEncode(syncReport!.toJson()),
      if (cloudSyncMetadata != null)
        StorageKeyRegistry.cloudSyncMetaV1: jsonEncode(<String, Object?>{
          ...cloudSyncMetadata!.toJson(),
          'alternateKey': false,
        }),
      if (campusStoragePayload != null)
        StorageKeyRegistry.csustCampusLocalV1: jsonEncode(campusStoragePayload),
      ...extraInitialPrefs,
    };
    if (themeModeOverride != null) {
      final prefs = DisplayPreferences(themeMode: themeModeOverride);
      values[StorageKeyRegistry.displayPreferencesV1] = prefs.encode();
    }
    return values;
  }
}

/// Canonical deterministic fixture catalog for offline demo mode & goldens.
abstract final class DemoDataCatalog {
  /// Fixed wall clock: `2026-10-15T14:30:00+08:00` (Thursday, Week 6).
  static final DateTime fixedNow = DateTime.utc(2026, 10, 15, 6, 30);

  static const String demoAccount = 'demo-student-2026';
  static const String demoPassword = 'demo-offline-password';
  static const String demoDisplayName = '林砚秋';
  static const String demoCampusStudentId = '202600001001';
  static const String demoCampusPassword = 'demo-campus-password';

  static const String primaryAssignmentId = 'cx:work:demo_c1:demo_z1:w101';
  static const String primaryManualEntryId = 'demo-manual-1';

  static DateTime _beijing(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
  ]) => DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
  ).subtract(const Duration(hours: 8));

  static String _noticeHex(int index) =>
      'cx:notice:${index.toRadixString(16).padLeft(64, '0')}';

  static Uint8List _deterministicMasterKey() =>
      Uint8List.fromList(List<int>.generate(32, (i) => (i * 17 + 42) & 0xFF));

  static List<CourseRef> demoCourses() {
    final termStart = _beijing(2026, 9, 7);
    final termEnd = _beijing(2027, 1, 15);
    return [
      CourseRef(
        courseId: 'demo_c1',
        clazzId: 'demo_z1',
        name: '数据结构与算法',
        teacherNames: const ['周明远'],
        clazzName: '计科 2501',
        courseStartAt: termStart,
        courseEndAt: termEnd,
      ),
      CourseRef(
        courseId: 'demo_c2',
        clazzId: 'demo_z2',
        name: '高等数学（上）',
        teacherNames: const ['陈静仪'],
        clazzName: '工科基础 A 班',
        courseStartAt: termStart,
        courseEndAt: termEnd,
      ),
      CourseRef(
        courseId: 'demo_c3',
        clazzId: 'demo_z3',
        name: '计算机组成原理',
        teacherNames: const ['林致远'],
        clazzName: '计科 2501',
        courseStartAt: termStart,
        courseEndAt: termEnd,
      ),
      CourseRef(
        courseId: 'demo_c4',
        clazzId: 'demo_z4',
        name: '大学英语（三）',
        teacherNames: const ['许清和'],
        clazzName: '英语进阶 04 班',
        courseStartAt: termStart,
        courseEndAt: termEnd,
      ),
    ];
  }

  static List<Assignment> demoAssignments() {
    final syncedAt = fixedNow.subtract(const Duration(minutes: 15));
    return [
      Assignment(
        id: primaryAssignmentId,
        courseName: '数据结构与算法',
        title: '红黑树插入与删除实验报告',
        deadlineAt: _beijing(2026, 10, 15, 21, 0),
        deadlineTrusted: true,
        publishedAt: _beijing(2026, 10, 10, 9, 0),
        requirementsText:
            '请提交 PDF 实验报告与核心代码压缩包：\n'
            '1. 给出左旋、右旋及插入修复的复杂度分析；\n'
            '2. 附 10 万条随机键插入与删除的实测耗时对比；\n'
            '3. 说明哨兵节点对边界分支的简化效果。',
        status: 'pending',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:work:demo_c3:demo_z3:w202',
        courseName: '计算机组成原理',
        title: 'Cache 映射方式与命中率计算',
        deadlineAt: _beijing(2026, 10, 15, 18, 0),
        deadlineTrusted: true,
        publishedAt: _beijing(2026, 10, 12, 10, 0),
        requirementsText: '完成课后习题 4.5、4.8，写出直接映射与四路组相联地址拆分过程。',
        status: 'pending',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:exam:demo_c2:demo_z2:e301',
        courseName: '高等数学（上）',
        title: '期中微积分随堂测验',
        deadlineAt: _beijing(2026, 10, 18, 10, 40),
        deadlineTrusted: true,
        requirementsText: '闭卷测验，请提前 15 分钟携带校园卡入场。',
        status: 'pending',
        lastSyncedAt: syncedAt,
        source: AssignmentSource.exam,
        exam: ExamInfo(
          examId: 'e301',
          courseId: 'demo_c2',
          clazzId: 'demo_z2',
          startAt: _beijing(2026, 10, 18, 9, 0),
          endAt: _beijing(2026, 10, 18, 10, 40),
          startTrusted: true,
          endTrusted: true,
          durationMinutes: 100,
          location: '云塘综合教学楼 A204',
          lifecycle: 'scheduled',
        ),
      ),
      Assignment(
        id: 'cx:work:demo_c4:demo_z4:w401',
        courseName: '大学英语（三）',
        title: 'Unit 4 Academic Essay Draft',
        deadlineAt: _beijing(2026, 10, 20, 23, 59),
        deadlineTrusted: true,
        publishedAt: _beijing(2026, 10, 13, 14, 0),
        requirementsText: '围绕技术伦理撰写 450 词以上议论文初稿，附参考文献格式。',
        status: 'pending',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:work:demo_c1:demo_z1:w102',
        courseName: '数据结构与算法',
        title: '图论最短路拓展思考题',
        deadlineAt: null,
        deadlineTrusted: true,
        publishedAt: _beijing(2026, 10, 14, 16, 0),
        requirementsText: '选做题，比较 Dijkstra 堆优化与 Bellman-Ford 的适用边界。',
        status: 'pending',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:work:demo_c2:demo_z2:w201',
        courseName: '高等数学（上）',
        title: '第 3 章定积分应用习题集',
        deadlineAt: _beijing(2026, 10, 14, 22, 0),
        deadlineTrusted: true,
        publishedAt: _beijing(2026, 10, 8, 8, 30),
        requirementsText: '手写拍照上传，注意步骤完整。',
        status: 'pending',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:work:demo_c4:demo_z4:w400',
        courseName: '大学英语（三）',
        title: 'Unit 3 Reading Reflection',
        deadlineAt: _beijing(2026, 10, 13, 22, 0),
        deadlineTrusted: true,
        completedAt: _beijing(2026, 10, 12, 20, 15),
        requirementsText: '提交阅读摘要与 3 个核心问题。',
        status: 'submitted',
        lastSyncedAt: syncedAt,
      ),
      Assignment(
        id: 'cx:work:demo_c3:demo_z3:w200',
        courseName: '计算机组成原理',
        title: '定点补码乘除法手算练习',
        deadlineAt: _beijing(2026, 10, 11, 22, 0),
        deadlineTrusted: true,
        completedAt: _beijing(2026, 10, 10, 19, 40),
        requirementsText: '使用 Booth 算法推导 4 组乘积结果。',
        status: 'graded',
        lastSyncedAt: syncedAt,
      ),
    ];
  }

  static StudyNotebook demoNotebook() {
    final updated = fixedNow.subtract(const Duration(hours: 2));
    return StudyNotebook(
      entries: [
        ManualEntry(
          id: primaryManualEntryId,
          title: '整理数据结构期中复习提纲',
          kind: ManualEntry.kindTodo,
          course: '数据结构与算法',
          location: '云塘图书馆 4F 研讨区',
          note: '重点梳理平衡树旋转、堆排序建堆复杂度与最小生成树例题。',
          at: _beijing(2026, 10, 16, 19, 30),
          done: false,
          remind: true,
          minutes: 30,
          updatedAt: updated,
        ),
        ManualEntry(
          id: 'demo-manual-2',
          title: '英语六级全真模拟测验',
          kind: ManualEntry.kindExam,
          course: '大学英语（三）',
          location: '理科楼 B301',
          note: '提前准备 2B 铅笔与耳机，按正式流程限时完成。',
          at: _beijing(2026, 10, 20, 14, 0),
          done: false,
          remind: true,
          minutes: 60,
          updatedAt: updated,
        ),
        ManualEntry(
          id: 'demo-manual-3',
          title: '提交大物实验预习报告',
          kind: ManualEntry.kindTodo,
          course: '大学物理实验',
          location: '工科二号楼实验中心',
          note: '已核对误差公式与数据记录表。',
          at: _beijing(2026, 10, 14, 18, 0),
          done: true,
          remind: false,
          minutes: 0,
          updatedAt: updated,
        ),
      ],
    );
  }

  static CourseNoticeCollection demoNotices() {
    final syncedAt = fixedNow.subtract(const Duration(minutes: 15));
    return CourseNoticeCollection(
      items: [
        CourseNotice(
          id: _noticeHex(1),
          courseId: 'demo_c1',
          clazzId: 'demo_z1',
          courseName: '数据结构与算法',
          senderName: '周明远',
          title: '本周五上机实验验收安排通知',
          summary: '请携带红黑树实验报告纸质草稿与源码，周五 14:00 在工科一号楼机房 A302 分组验收。',
          publishedAt: _beijing(2026, 10, 15, 10, 20),
          publishedTrusted: true,
          extractedEventAt: _beijing(2026, 10, 16, 14, 0),
          extractedEventTrusted: true,
          platformUnread: true,
          localRead: false,
          lastSyncedAt: syncedAt,
        ),
        CourseNotice(
          id: _noticeHex(2),
          courseId: 'demo_c2',
          clazzId: 'demo_z2',
          courseName: '高等数学（上）',
          senderName: '陈静仪',
          title: '期中随堂测验范围说明',
          summary: '测验范围覆盖第 1 至第 3 章，含极限、导数应用与定积分基本方法，不考反常积分。',
          publishedAt: _beijing(2026, 10, 14, 17, 10),
          publishedTrusted: true,
          platformUnread: false,
          localRead: true,
          lastSyncedAt: syncedAt,
        ),
        CourseNotice(
          id: _noticeHex(3),
          courseId: 'demo_c3',
          clazzId: 'demo_z3',
          courseName: '计算机组成原理',
          senderName: '林致远',
          title: '第 4 章课件与习题勘误已上传',
          summary: '已更正组相联映射例题中的块内偏移位数说明，请按新版课件复习。',
          publishedAt: _beijing(2026, 10, 13, 19, 30),
          publishedTrusted: true,
          platformUnread: false,
          localRead: true,
          lastSyncedAt: syncedAt,
        ),
        CourseNotice(
          id: _noticeHex(4),
          courseId: 'demo_c1',
          clazzId: 'demo_z1',
          courseName: '数据结构与算法',
          senderName: '学习通知',
          title: '作业结束提醒',
          summary: '《红黑树插入与删除实验报告》将于今晚 21:00 截止，请及时提交。',
          publishedAt: _beijing(2026, 10, 15, 13, 0),
          publishedTrusted: true,
          platformUnread: true,
          localRead: false,
          lastSyncedAt: syncedAt,
        ),
      ],
    );
  }

  static CourseChapterCatalog demoChapters() {
    final syncedAt = fixedNow.subtract(const Duration(minutes: 15));
    return CourseChapterCatalog(
      byCourse: {
        'demo_c1:demo_z1': CourseChapterSnapshot(
          courseId: 'demo_c1',
          clazzId: 'demo_z1',
          courseName: '数据结构与算法',
          completedPoints: 14,
          totalPoints: 18,
          progressTrusted: true,
          lastSyncedAt: syncedAt,
          nodes: const [
            ChapterNode(
              sectionId: 'cx:chapter:demo_c1:1',
              level: 0,
              code: '第 1 章',
              title: '线性表与栈队列',
              state: ChapterTaskState.completed,
            ),
            ChapterNode(
              sectionId: 'cx:chapter:demo_c1:1.1',
              level: 1,
              code: '1.1',
              title: '顺序表与链表性能比较',
              state: ChapterTaskState.completed,
            ),
            ChapterNode(
              sectionId: 'cx:chapter:demo_c1:2',
              level: 0,
              code: '第 2 章',
              title: '平衡树与检索结构',
              state: ChapterTaskState.pendingPoints,
              pendingPoints: 2,
            ),
            ChapterNode(
              sectionId: 'cx:chapter:demo_c1:2.1',
              level: 1,
              code: '2.1',
              title: '红黑树性质与旋转修复',
              state: ChapterTaskState.pendingPoints,
              pendingPoints: 2,
            ),
          ],
        ),
        'demo_c3:demo_z3': CourseChapterSnapshot(
          courseId: 'demo_c3',
          clazzId: 'demo_z3',
          courseName: '计算机组成原理',
          completedPoints: 10,
          totalPoints: 12,
          progressTrusted: true,
          lastSyncedAt: syncedAt,
          nodes: const [
            ChapterNode(
              sectionId: 'cx:chapter:demo_c3:4',
              level: 0,
              code: '第 4 章',
              title: '存储系统与 Cache',
              state: ChapterTaskState.pendingPoints,
              pendingPoints: 1,
            ),
            ChapterNode(
              sectionId: 'cx:chapter:demo_c3:4.2',
              level: 1,
              code: '4.2',
              title: '组相联映射与替换策略',
              state: ChapterTaskState.pendingPoints,
              pendingPoints: 1,
            ),
          ],
        ),
      },
    );
  }

  static Map<String, Object?> demoCampusStoragePayload() {
    final owner = AccountIdentity.hash(demoCampusStudentId);
    final updatedAtMs = fixedNow
        .subtract(const Duration(minutes: 20))
        .millisecondsSinceEpoch;
    final termFirstDay = _beijing(
      2026,
      9,
      7,
    ); // Monday -> 2026-10-15 is Week 6 Thu
    final allWeeks = {for (var w = 1; w <= 16; w++) w};

    final schedule = CampusDataset(
      semester: '2026-2027-1',
      semesters: const ['2026-2027-1', '2025-2026-2'],
      firstDay: termFirstDay,
      meetings: [
        CampusMeeting(
          title: '数据结构与算法',
          weekday: DateTime.monday,
          weeks: allWeeks,
          firstPeriod: 1,
          lastPeriod: 2,
          room: '云塘综合教学楼 A204',
          teacher: '周明远',
        ),
        CampusMeeting(
          title: '高等数学（上）',
          weekday: DateTime.tuesday,
          weeks: allWeeks,
          firstPeriod: 3,
          lastPeriod: 4,
          room: '理科楼 B202',
          teacher: '陈静仪',
        ),
        CampusMeeting(
          title: '计算机组成原理',
          weekday: DateTime.wednesday,
          weeks: allWeeks,
          firstPeriod: 5,
          lastPeriod: 6,
          room: '工科一号楼 B405',
          teacher: '林致远',
        ),
        CampusMeeting(
          title: '大学英语（三）',
          weekday: DateTime.thursday,
          weeks: allWeeks,
          firstPeriod: 1,
          lastPeriod: 2,
          room: '文科楼 C301',
          teacher: '许清和',
        ),
        CampusMeeting(
          title: '操作系统原理',
          weekday: DateTime.thursday,
          weeks: allWeeks,
          firstPeriod: 7,
          lastPeriod: 8,
          room: '工科一号楼 A306',
          teacher: '沈知行',
        ),
        CampusMeeting(
          title: '数据结构实验',
          weekday: DateTime.friday,
          weeks: allWeeks,
          firstPeriod: 5,
          lastPeriod: 6,
          room: '工科一号楼机房 A302',
          teacher: '周明远',
        ),
      ],
    );

    final grades = const CampusDataset(
      semester: '2025-2026-2',
      semesters: ['2025-2026-2', '2025-2026-1'],
      entries: [
        CampusEntry(
          id: 'g-1',
          title: '程序设计基础（C++）',
          subtitle: '94 · 绩点 4.4 · 3.5 学分',
          details: {'成绩': '94', '学分': '3.5', '绩点': '4.4', '课程性质': '必修'},
        ),
        CampusEntry(
          id: 'g-2',
          title: '线性代数',
          subtitle: '91 · 绩点 4.1 · 3.0 学分',
          details: {'成绩': '91', '学分': '3.0', '绩点': '4.1', '课程性质': '必修'},
        ),
        CampusEntry(
          id: 'g-3',
          title: '离散数学',
          subtitle: '89 · 绩点 3.9 · 3.0 学分',
          details: {'成绩': '89', '学分': '3.0', '绩点': '3.9', '课程性质': '必修'},
        ),
        CampusEntry(
          id: 'g-4',
          title: '大学英语（二）',
          subtitle: '88 · 绩点 3.8 · 2.5 学分',
          details: {'成绩': '88', '学分': '2.5', '绩点': '3.8', '课程性质': '必修'},
        ),
      ],
    );

    final exams = CampusDataset(
      semester: '2026-2027-1',
      entries: [
        CampusEntry(
          id: 'ce-1',
          title: '高等数学（上）期中测试',
          subtitle: '10月18日 09:00–10:40 · 云塘综合教学楼 A204',
          details: {'地点': '云塘综合教学楼 A204', '座位号': '18'},
          startAt: _beijing(2026, 10, 18, 9, 0),
          endAt: _beijing(2026, 10, 18, 10, 40),
          eventKind: CampusEventKind.exam,
        ),
      ],
    );

    final physics = CampusDataset(
      semester: '2026-2027-1',
      entries: [
        CampusEntry(
          id: 'phy-1',
          title: '迈克尔逊干涉仪测波长',
          subtitle: '10月17日 14:00–16:30 · 工科二号楼 305',
          details: {'教室': '工科二号楼 305', '指导教师': '赵明诚'},
          startAt: _beijing(2026, 10, 17, 14, 0),
          endAt: _beijing(2026, 10, 17, 16, 30),
          eventKind: CampusEventKind.phy,
        ),
      ],
    );

    final mooc = CampusDataset(
      semester: '2026-2027-1',
      entries: [
        CampusEntry(
          id: 'mooc-1',
          title: '工程伦理导论 · 第 3 讲在线测验',
          subtitle: '截止 10月19日 22:00',
          details: {'类别': '测验', '课程': '工程伦理导论'},
          endAt: _beijing(2026, 10, 19, 22, 0),
          eventKind: CampusEventKind.mooc,
        ),
      ],
    );

    const electricity = CampusDataset(
      entries: [
        CampusEntry(
          id: 'elec-1',
          title: '剩余电量 86.4 度',
          subtitle: '云塘 · 至诚轩 1 栋 · 408',
          details: {'剩余电量': '86.4 度', '状态': '供电正常'},
        ),
      ],
    );

    Map<String, Object?> wrap(CampusDataset dataset) => {
      'at': updatedAtMs,
      'payload': dataset.toJson(),
    };

    return {
      'epoch': 1,
      'owner': owner,
      'campusUnbindingPending': false,
      'showSchedule': true,
      'gradeDetails': const <String, Object?>{},
      'dorm': {
        'site': CampusCardSite.yuntang.name,
        'building': 'demo_bldg_1',
        'buildingLabel': '至诚轩 1 栋',
        'room': 'demo_room_408',
        'roomLabel': '408',
      },
      'data': {
        CampusSource.schedule.name: wrap(schedule),
        CampusSource.grades.name: wrap(grades),
        CampusSource.exams.name: wrap(exams),
        CampusSource.physics.name: wrap(physics),
        CampusSource.mooc.name: wrap(mooc),
        CampusSource.electricity.name: wrap(electricity),
      },
    };
  }

  static SyncReport demoSuccessSyncReport() {
    final syncedAt = fixedNow.subtract(const Duration(minutes: 15));
    return SyncReport(
      phase: SyncPhase.success,
      attemptedAt: syncedAt,
      lastDataSuccessAt: syncedAt,
      lastCurrentSuccessAt: syncedAt,
      lastFullSuccessAt: syncedAt,
      syncScope: AssignmentSyncScope.current,
      plannedCourses: 4,
      skippedCourses: 2,
      skippedEndedCourses: 2,
      reusedWorkDetails: 5,
      reusedWorkLists: 1,
      succeededCourses: 4,
      failedCourses: 0,
      sourceResults: const [
        SyncSourceResult(
          source: 'courseWork',
          phase: SyncSourcePhase.success,
          succeededCourses: 4,
          recordCount: 7,
        ),
        SyncSourceResult(
          source: 'exam',
          phase: SyncSourcePhase.success,
          succeededCourses: 1,
          recordCount: 1,
        ),
        SyncSourceResult(
          source: 'courseNotices',
          phase: SyncSourcePhase.success,
          succeededCourses: 3,
          recordCount: 4,
        ),
      ],
    );
  }

  static SyncReport demoPartialSyncReport() {
    final lastFullAt = fixedNow.subtract(const Duration(hours: 3));
    final attemptedAt = fixedNow.subtract(const Duration(minutes: 8));
    return SyncReport(
      phase: SyncPhase.partial,
      attemptedAt: attemptedAt,
      lastDataSuccessAt: attemptedAt,
      lastCurrentSuccessAt: lastFullAt,
      lastFullSuccessAt: lastFullAt,
      syncScope: AssignmentSyncScope.current,
      plannedCourses: 4,
      skippedCourses: 2,
      skippedEndedCourses: 2,
      reusedWorkDetails: 3,
      reusedWorkLists: 1,
      succeededCourses: 3,
      failedCourses: 1,
      issues: const [
        SyncIssue(
          SyncIssueKind.network,
          '《计算机组成原理》作业列表请求超时，已保留上次读取记录',
          courseKey: 'demo_c3:demo_z3',
          stage: 'workList',
          elapsedMs: 12000,
        ),
        SyncIssue(
          SyncIssueKind.rateLimited,
          '学习通接口返回限流提示，稍后可重试快速刷新',
          stage: 'courseNotices',
          httpStatus: 429,
          retryAfterSeconds: 60,
        ),
      ],
      sourceResults: const [
        SyncSourceResult(
          source: 'courseWork',
          phase: SyncSourcePhase.partial,
          succeededCourses: 3,
          failedCourses: 1,
          recordCount: 6,
          unconfirmedCount: 1,
          reasonCodes: ['networkTimeout'],
        ),
        SyncSourceResult(
          source: 'exam',
          phase: SyncSourcePhase.success,
          succeededCourses: 1,
          recordCount: 1,
        ),
        SyncSourceResult(
          source: 'courseNotices',
          phase: SyncSourcePhase.partial,
          succeededCourses: 2,
          failedCourses: 1,
          recordCount: 4,
          reasonCodes: ['rateLimited'],
        ),
      ],
    );
  }

  /// Builds the fixed offline payload for [scenario].
  ///
  /// Async only because `cloudSyncEnabledWithRecovery` derives a valid
  /// `vaultId` from the deterministic demo master key via PBKDF2/HKDF so
  /// `CloudSyncMetadata` validation passes without shortcuts.
  static Future<DemoScenarioData> buildScenario(DemoScenario scenario) async {
    switch (scenario) {
      case DemoScenario.loggedOutOnboarding:
        return DemoScenarioData(
          scenario: scenario,
          clockNow: fixedNow,
          authenticated: false,
        );
      case DemoScenario.fullMixedTimeline:
        return DemoScenarioData(
          scenario: scenario,
          clockNow: fixedNow,
          authenticated: true,
          account: demoAccount,
          password: demoPassword,
          displayName: demoDisplayName,
          courses: demoCourses(),
          assignments: demoAssignments(),
          pinnedIds: const {primaryAssignmentId},
          notebook: demoNotebook(),
          notices: demoNotices(),
          chapters: demoChapters(),
          syncReport: demoSuccessSyncReport(),
          lastSyncAt: fixedNow.subtract(const Duration(minutes: 15)),
          campusCredentials: const CampusCredentials(
            studentId: demoCampusStudentId,
            password: demoCampusPassword,
          ),
          campusStoragePayload: demoCampusStoragePayload(),
        );
      case DemoScenario.partialSyncWithIssue:
        return DemoScenarioData(
          scenario: scenario,
          clockNow: fixedNow,
          authenticated: true,
          account: demoAccount,
          password: demoPassword,
          displayName: demoDisplayName,
          courses: demoCourses(),
          assignments: demoAssignments(),
          pinnedIds: const {primaryAssignmentId},
          notebook: demoNotebook(),
          notices: demoNotices(),
          chapters: demoChapters(),
          syncReport: demoPartialSyncReport(),
          lastSyncAt: fixedNow.subtract(const Duration(hours: 3)),
          campusCredentials: const CampusCredentials(
            studentId: demoCampusStudentId,
            password: demoCampusPassword,
          ),
          campusStoragePayload: demoCampusStoragePayload(),
        );
      case DemoScenario.cloudSyncEnabledWithRecovery:
        final masterKey = _deterministicMasterKey();
        final accountHash = AccountIdentity.hash(demoAccount);
        final material = await CloudSyncKeyMaterial.derive(
          masterKey: masterKey,
          accountHash: accountHash,
        );
        final syncedAt = fixedNow.subtract(const Duration(minutes: 10));
        final cloudMeta = CloudSyncMetadata(
          enabled: true,
          vaultId: material.vaultId,
          localWriterSeed: '1'.padLeft(64, 'a'),
          lastServerSeq: 12,
          lastSyncedAt: syncedAt,
        );
        return DemoScenarioData(
          scenario: scenario,
          clockNow: fixedNow,
          authenticated: true,
          account: demoAccount,
          password: demoPassword,
          displayName: demoDisplayName,
          courses: demoCourses(),
          assignments: demoAssignments(),
          pinnedIds: const {primaryAssignmentId},
          notebook: demoNotebook(),
          notices: demoNotices(),
          chapters: demoChapters(),
          syncReport: demoSuccessSyncReport(),
          lastSyncAt: fixedNow.subtract(const Duration(minutes: 15)),
          campusCredentials: const CampusCredentials(
            studentId: demoCampusStudentId,
            password: demoCampusPassword,
          ),
          campusStoragePayload: demoCampusStoragePayload(),
          cloudSyncEnabled: true,
          cloudSyncMasterKey: masterKey,
          cloudSyncMetadata: cloudMeta,
        );
      case DemoScenario.componentTokensAndStates:
        return DemoScenarioData(
          scenario: scenario,
          clockNow: fixedNow,
          authenticated: true,
          account: demoAccount,
          password: demoPassword,
          displayName: demoDisplayName,
          courses: demoCourses(),
          assignments: demoAssignments(),
          pinnedIds: const {primaryAssignmentId},
          notebook: demoNotebook(),
          notices: demoNotices(),
          chapters: demoChapters(),
          syncReport: demoSuccessSyncReport(),
          lastSyncAt: fixedNow.subtract(const Duration(minutes: 15)),
        );
    }
  }

  /// Deterministic healthy reminder diagnostics for offline demo surfaces.
  static ReminderHealth demoReminderHealth() => const ReminderHealth(
    notifications: true,
    exact: true,
    assignmentChannel: ReminderChannelHealth(
      ReminderChannelStatus.enabled,
      importance: 4,
      channelId: DeadlineChannelIds.assignmentV3,
      customSound: true,
      vibrationEnabled: true,
      lockscreenVisibility: 1,
    ),
    assignmentUpdatesChannel: ReminderChannelHealth(
      ReminderChannelStatus.enabled,
      importance: 4,
      channelId: DeadlineChannelIds.assignmentUpdatesV3,
      customSound: true,
      vibrationEnabled: true,
      lockscreenVisibility: 1,
    ),
    summaryChannel: ReminderChannelHealth(
      ReminderChannelStatus.enabled,
      importance: 3,
      channelId: DeadlineChannelIds.summaryV3,
    ),
    manualChannel: ReminderChannelHealth(
      ReminderChannelStatus.enabled,
      importance: 4,
      channelId: DeadlineChannelIds.manualV3,
      customSound: true,
      vibrationEnabled: true,
    ),
    activeDeadlineChannelId: DeadlineChannelIds.assignmentV3,
    v3DeadlineChannel: ReminderChannelHealth(
      ReminderChannelStatus.enabled,
      importance: 4,
      channelId: DeadlineChannelIds.assignmentV3,
      customSound: true,
      vibrationEnabled: true,
    ),
    ignoringBatteryOptimizations: true,
    lockscreenShowNotifications: true,
    lockscreenAllowPrivateNotifications: true,
    ringerMode: 'normal',
    interruptionFilter: 'all',
    notificationStreamVolume: 5,
    notificationStreamMaxVolume: 7,
    notificationStreamMuted: false,
    pending: 4,
    summaryPending: 1,
    manualPending: 2,
    scheduleRecoveryPending: false,
  );
}
