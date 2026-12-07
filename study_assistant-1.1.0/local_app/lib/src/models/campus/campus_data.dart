import '../beijing_time.dart';

class CampusCredentials {
  const CampusCredentials({
    required this.studentId,
    required this.password,
    this.physicsPassword,
  });

  final String studentId;
  final String password;
  final String? physicsPassword;
}

enum CampusSource {
  schedule('课表'),
  grades('成绩'),
  exams('考试'),
  physics('大物实验'),
  mooc('校内网课'),
  classrooms('空教室'),
  electricity('宿舍电量');

  const CampusSource(this.label);
  final String label;
}

enum CampusCardSite {
  yuntang('云塘', '1', '448'),
  jinpenling('金盆岭', '22', '468');

  const CampusCardSite(this.label, this.id, this.feeItem);
  final String label;
  final String id;
  final String feeItem;
}

typedef CampusCardOption = ({String id, String label});
typedef CampusDorm = ({
  CampusCardSite site,
  CampusCardOption building,
  CampusCardOption room
});
typedef CampusClassroomQuery = ({
  int week,
  int weekday,
  int firstPeriod,
  int lastPeriod,
  String campus
});

enum CampusEventKind {
  exam('考试'),
  phy('大物实验'),
  mooc('校内网课');

  const CampusEventKind(this.label);
  final String label;
}

class CampusEntry {
  const CampusEntry({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.details = const {},
    this.startAt,
    this.endAt,
    this.eventKind,
    this.completed = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final Map<String, String> details;
  final DateTime? startAt;
  final DateTime? endAt;
  final CampusEventKind? eventKind;
  final bool completed;
  DateTime? get alertAt => eventKind == CampusEventKind.mooc ? endAt : startAt;
  bool get isExam =>
      eventKind == CampusEventKind.exam ||
      (eventKind == CampusEventKind.mooc && details['类别'] == '测验');
  bool isInProgressAt(DateTime now) =>
      (eventKind == CampusEventKind.exam || eventKind == CampusEventKind.phy) &&
      !completed &&
      startAt?.isAfter(now) == false &&
      endAt?.isAfter(now) == true;
  String? get deepLinkId =>
      eventKind == null ? null : 'c:${eventKind!.name}:$id';

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'details': details,
        'startAt': startAt?.toUtc().millisecondsSinceEpoch,
        'endAt': endAt?.toUtc().millisecondsSinceEpoch,
        'eventKind': eventKind?.name,
        'completed': completed,
      };

  factory CampusEntry.fromJson(Map<String, dynamic> json) {
    DateTime? time(String name) {
      final value = json[name];
      return value == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(value as int, isUtc: true);
    }

    return CampusEntry(
      id: json['id'] as String,
      title: json['title'] as String,
      subtitle: json['subtitle'] as String,
      details: Map<String, String>.from(json['details'] as Map),
      startAt: time('startAt'),
      endAt: time('endAt'),
      eventKind: CampusEventKind.values
          .where((kind) => kind.name == json['eventKind'])
          .firstOrNull,
      completed: json['completed'] == true,
    );
  }
}

class CampusMeeting {
  const CampusMeeting({
    required this.title,
    required this.weekday,
    required this.weeks,
    required this.firstPeriod,
    required this.lastPeriod,
    this.room = '',
    this.teacher = '',
  });

  final String title;
  final int weekday;
  final Set<int> weeks;
  final int firstPeriod;
  final int lastPeriod;
  final String room;
  final String teacher;

  Map<String, Object> toJson() => {
        'title': title,
        'weekday': weekday,
        'weeks': weeks.toList(),
        'firstPeriod': firstPeriod,
        'lastPeriod': lastPeriod,
        'room': room,
        'teacher': teacher,
      };

  factory CampusMeeting.fromJson(Map<String, dynamic> json) => CampusMeeting(
        title: json['title'] as String,
        weekday: json['weekday'] as int,
        weeks: (json['weeks'] as List).cast<int>().toSet(),
        firstPeriod: json['firstPeriod'] as int,
        lastPeriod: json['lastPeriod'] as int,
        room: json['room'] as String,
        teacher: json['teacher'] as String,
      );
}

class CampusDataset {
  static const int currentWeekdaySchema = 2;

  const CampusDataset({
    this.entries = const [],
    this.meetings = const [],
    this.firstDay,
    this.notes = const [],
    this.semesters = const [],
    this.semester,
    this.weekdaySchema = currentWeekdaySchema,
  });

  final List<CampusEntry> entries;
  final List<CampusMeeting> meetings;
  final DateTime? firstDay;
  final List<String> notes;
  final List<String> semesters;
  final String? semester;
  final int weekdaySchema;

  int? weekAt(DateTime instant) {
    final start = firstDay;
    if (start == null) return null;
    final days = instant.toUtc().difference(start).inDays;
    return instant.isBefore(start) ? null : days ~/ 7 + 1;
  }

  double? get weightedGradePoint {
    var totalCredits = 0.0;
    var points = 0.0;
    for (final entry in entries) {
      final credit = double.tryParse(entry.details['学分'] ?? '');
      final point = double.tryParse(entry.details['绩点'] ?? '');
      if (credit == null ||
          point == null ||
          !credit.isFinite ||
          !point.isFinite ||
          credit <= 0 ||
          point < 0) {
        continue;
      }
      totalCredits += credit;
      points += credit * point;
    }
    return totalCredits == 0 ? null : points / totalCredits;
  }

  Map<String, Object?> toJson() => {
        'entries': entries.map((entry) => entry.toJson()).toList(),
        'meetings': meetings.map((meeting) => meeting.toJson()).toList(),
        'firstDay': firstDay?.toUtc().millisecondsSinceEpoch,
        'notes': notes,
        'semesters': semesters,
        'semester': semester,
        'weekdaySchema': weekdaySchema,
      };

  factory CampusDataset.fromJson(Map<String, dynamic> json) {
    final parsedFirstDay = json['firstDay'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['firstDay'] as int,
            isUtc: true)
        : null;
    final rawMeetings = (json['meetings'] as List)
        .cast<Map<String, dynamic>>()
        .map(CampusMeeting.fromJson)
        .toList();
    final rawSchema = json['weekdaySchema'] as int?;
    final needsLegacySundayShift = rawSchema == null &&
        parsedFirstDay != null &&
        rawMeetings.isNotEmpty &&
        BeijingTime.wallClock(parsedFirstDay).weekday == DateTime.sunday;
    final meetings = needsLegacySundayShift
        ? [
            for (final m in rawMeetings)
              CampusMeeting(
                title: m.title,
                weekday: m.weekday == 1
                    ? DateTime.sunday
                    : (m.weekday >= 2 && m.weekday <= 7
                        ? m.weekday - 1
                        : m.weekday),
                weeks: m.weeks,
                firstPeriod: m.firstPeriod,
                lastPeriod: m.lastPeriod,
                room: m.room,
                teacher: m.teacher,
              ),
          ]
        : rawMeetings;
    return CampusDataset(
      entries: (json['entries'] as List)
          .cast<Map<String, dynamic>>()
          .map(CampusEntry.fromJson)
          .toList(),
      meetings: meetings,
      firstDay: parsedFirstDay,
      notes: (json['notes'] as List).cast<String>(),
      semesters: (json['semesters'] as List?)?.cast<String>() ?? const [],
      semester: json['semester'] as String?,
      weekdaySchema: rawSchema ?? currentWeekdaySchema,
    );
  }
}
