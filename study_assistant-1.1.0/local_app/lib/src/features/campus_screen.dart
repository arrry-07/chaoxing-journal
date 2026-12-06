import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/transient_feedback.dart';
import '../models/beijing_time.dart';
import '../models/campus/campus_data.dart';
import '../services/campus_store.dart';
import 'widgets/journal_feature_card.dart';
import 'widgets/journal_grouped_card.dart';

class CampusScreen extends StatefulWidget {
  const CampusScreen(
      {super.key, required this.store, this.source, this.focusId});
  final CampusStore store;
  final CampusSource? source;
  final String? focusId;

  static const paths = <CampusSource, String>{
    CampusSource.schedule: '/campus/schedule',
    CampusSource.grades: '/campus/grades',
    CampusSource.exams: '/campus/exams',
    CampusSource.physics: '/campus/physics-lab',
    CampusSource.mooc: '/campus/mooc',
    CampusSource.classrooms: '/campus/classrooms',
  };

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  CampusStore get store => widget.store;
  final _focusKey = GlobalKey();
  int _week = 1;
  int _day = 1;
  int _period = 1;
  int _lastPeriod = 2;
  String _campus = '';
  bool _choosingDorm = false;
  CampusDataset? _selectedSchedule;
  String? _selectedScheduleSemester;
  int? _scheduleWeek;
  String? _gradeSemester;

  static const _gatewayDisclosure =
      '手机至学校统一认证与 WebVPN 网关全程使用 HTTPS，校内老系统由学校网关在内网代转。';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _focusKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target);
      } else {
        final source = widget.source;
        if (source != null &&
            source != CampusSource.classrooms &&
            store.isBound &&
            store.data(source) == null) {
          store.refresh(source);
        }
      }
    });
  }

  Future<void> _signIn() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CampusLoginDialog(store: store),
    );
    store.cancelSignIn();
  }

  Future<void> _unbind() async {
    if (!store.unbindingPending) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('解除校园账号绑定？'),
          content: const Text('将清理本机保存的校园账号、校园记录和校园提醒。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('解除绑定')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await store.unbind();
    } on Object {
      if (mounted) showJournalMessage(context, '校园记录仍在清理，请稍后重试');
    }
  }

  Future<void> _refresh() async {
    final source = widget.source;
    if (source == null || !store.isBound || store.isRefreshing(source)) return;
    if (source == CampusSource.classrooms && _lastPeriod < _period) {
      showJournalMessage(context, '结束节次不能早于开始节次');
      return;
    }
    await store.refresh(source,
        classroom: source == CampusSource.classrooms
            ? (
                week: _week,
                weekday: _day,
                firstPeriod: _period,
                lastPeriod: _lastPeriod,
                campus: _campus
              )
            : null);
    if (mounted && source == CampusSource.schedule) {
      setState(() {
        _selectedSchedule = null;
        _selectedScheduleSemester = null;
        _scheduleWeek = null;
      });
    }
  }

  Future<void> _physicsPassword() async {
    var value = '';
    final password = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('大物实验平台密码'),
        content: TextField(
            obscureText: true,
            onChanged: (text) => value = text,
            decoration: const InputDecoration(labelText: '独立密码')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
          FilledButton(
              onPressed: () {
                if (value.isNotEmpty) Navigator.pop(dialog, value);
              },
              child: const Text('验证并刷新')),
        ],
      ),
    );
    if (password != null && mounted) {
      await store.refresh(CampusSource.physics, physicsPassword: password);
    }
  }

  Future<T?> _choose<T>(
      String title, List<T> choices, String Function(T) label) {
    return showDialog<T>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final choice in choices)
            ListTile(
                title: Text(label(choice)),
                onTap: () => Navigator.pop(dialog, choice)),
          if (choices.isEmpty) const Text('学校暂未返回可选项'),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('取消'))
        ],
      ),
    );
  }

  Future<void> _selectDorm() async {
    if (_choosingDorm) return;
    setState(() => _choosingDorm = true);
    final epoch = store.campusBindingEpoch;
    try {
      final site =
          await _choose('选择校区', CampusCardSite.values, (site) => site.label);
      if (site == null || !mounted || store.campusBindingEpoch != epoch) return;
      final buildings = await store.buildings(site);
      if (!mounted || store.campusBindingEpoch != epoch) return;
      final building = await _choose('选择宿舍楼', buildings, (item) => item.label);
      if (building == null || !mounted || store.campusBindingEpoch != epoch) {
        return;
      }
      final rooms = await store.rooms(site, building.id);
      if (!mounted || store.campusBindingEpoch != epoch) return;
      final room = await _choose('选择房间', rooms, (item) => item.label);
      if (room == null || !mounted || store.campusBindingEpoch != epoch) return;
      await store.refresh(CampusSource.electricity,
          dorm: (site: site, building: building, room: room));
    } on Object {
      if (mounted && store.campusBindingEpoch == epoch) {
        showJournalMessage(context, '宿舍资料暂时无法查询');
      }
    } finally {
      if (mounted) setState(() => _choosingDorm = false);
    }
  }

  Future<void> _details(CampusEntry entry, bool grade) async {
    final epoch = store.campusBindingEpoch;
    final details = <String, String>{...entry.details};
    if (grade) {
      try {
        details.addAll(await store.gradeDetail(entry.id));
      } on Object {
        details['明细'] = '暂时无法读取';
      }
    }
    if (!mounted || store.campusBindingEpoch != epoch) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(entry.title),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entry.subtitle.isNotEmpty) Text(entry.subtitle),
            if (entry.startAt != null) Text('开始 ${_stamp(entry.startAt!)}'),
            if (entry.endAt != null) Text('结束 ${_stamp(entry.endAt!)}'),
            for (final value in details.entries)
              if (value.value.isNotEmpty) Text('${value.key}  ${value.value}'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('关闭'))
        ],
      ),
    );
  }

  static String _stamp(DateTime time) =>
      DateFormat('M月d日 HH:mm').format(BeijingTime.wallClock(time));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final source = widget.source;
          final journal = Journal.of(context);
          return Scaffold(
            backgroundColor: journal.paper,
            appBar: AppBar(
              backgroundColor: journal.paper,
              title: Text(source?.label ?? '长沙理工校园服务'),
              actions: [
                if (source != null && store.isBound)
                  IconButton(
                      tooltip: '刷新',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: store.isRefreshing(source) ? null : _refresh),
              ],
            ),
            body: ListView(
              padding: JournalLayout.subpagePadding(context),
              children: [
                if (store.storageIssue case final issue?)
                  Text(issue, style: journal.metadata),
                if (store.unbindingPending)
                  JournalGroupedCard(children: [
                    JournalGroupTile(title: '继续清理校园记录', onTap: _unbind),
                  ])
                else if (!store.isBound) ...[
                  JournalFeatureCard(
                      icon: Icons.account_balance_rounded,
                      title: '绑定校园账号',
                      subtitle: '绑定长沙理工统一认证账号后即可查看校园记录',
                      onTap: _signIn),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(_gatewayDisclosure, style: journal.metadata),
                  ),
                ] else if (source == null)
                  ..._overview(context)
                else
                  ..._sourceView(context, source),
              ],
            ),
          );
        },
      );

  List<Widget> _overview(BuildContext context) {
    final power = store.data(CampusSource.electricity)?.entries.firstOrNull;
    return [
      JournalGroupedCard(children: [
        for (final entry in CampusScreen.paths.entries)
          JournalGroupTile(
              title: entry.key.label, onTap: () => context.push(entry.value)),
      ]),
      const SizedBox(height: 12),
      JournalGroupedCard(title: '宿舍电量', children: [
        JournalGroupTile(
            title: power?.title ?? '选择宿舍',
            subtitle: power?.subtitle,
            onTap: _choosingDorm ? null : _selectDorm),
        if (store.dorm != null)
          JournalGroupTile(
              title: '刷新电量',
              onTap: store.isRefreshing(CampusSource.electricity)
                  ? null
                  : () => store.refresh(CampusSource.electricity)),
        if (store.error(CampusSource.electricity) case final message?)
          JournalGroupTile(title: message, showChevron: false),
      ]),
      const SizedBox(height: 12),
      JournalGroupedCard(children: [
        SwitchListTile(
            title: const Text('首页显示今日下节课'),
            value: store.showScheduleOnHome,
            onChanged: (value) async {
              try {
                await store.setShowSchedule(value);
              } on Object {
                if (context.mounted) showJournalMessage(context, '暂时无法保存显示设置');
              }
            }),
        JournalGroupTile(title: '重新验证校园账号', onTap: _signIn),
        JournalGroupTile(title: '解除校园账号绑定', onTap: _unbind),
      ]),
    ];
  }

  List<Widget> _sourceView(BuildContext context, CampusSource source) {
    final data = store.data(source);
    final allEntries = data?.entries ?? const <CampusEntry>[];
    final terms = allEntries
        .map((entry) => entry.details['学期'])
        .whereType<String>()
        .where((term) => term.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    final entries =
        source == CampusSource.grades && terms.contains(_gradeSemester)
            ? allEntries
                .where((entry) => entry.details['学期'] == _gradeSemester)
                .toList()
            : allEntries;
    final focus =
        entries.where((entry) => entry.id == widget.focusId).firstOrNull;
    final notice = store.error(source);
    return [
      if (source == CampusSource.classrooms)
        JournalGroupedCard(title: '查询时段', children: [
          JournalGroupTile(
              title: '校区',
              trailingText: _campus == '1'
                  ? '云塘'
                  : _campus == '2'
                      ? '金盆岭'
                      : '全部',
              onTap: () async {
                final value = await _choose(
                    '选择校区',
                    ['', '1', '2'],
                    (value) => value == '1'
                        ? '云塘'
                        : value == '2'
                            ? '金盆岭'
                            : '全部');
                if (value != null && mounted) setState(() => _campus = value);
              }),
          _number('周次', _week, 30, (value) => _week = value),
          _number('星期', _day, 7, (value) => _day = value),
          _number('开始节次', _period, 12, (value) => _period = value),
          _number('结束节次', _lastPeriod, 12, (value) => _lastPeriod = value),
          JournalGroupTile(title: '查询空教室', onTap: _refresh),
        ]),
      if (store.isRefreshing(source)) const LinearProgressIndicator(),
      if (notice != null) ...[
        const SizedBox(height: 10),
        Text(notice, style: Journal.of(context).metadata),
        if (source == CampusSource.physics && notice == '大物实验平台拒绝了密码')
          TextButton(
              onPressed: _physicsPassword, child: const Text('验证大物实验独立密码')),
        if (notice.contains('重新验证'))
          TextButton(onPressed: _signIn, child: const Text('重新验证')),
      ],
      if (store.updatedAt(source) case final updated?)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('${_stamp(updated)} 更新',
                style: Journal.of(context).metadata)),
      if (focus != null)
        JournalGroupedCard(
          key: _focusKey,
          emphasized: true,
          title: '通知对应的记录',
          children: [_entry(focus, false)],
        ),
      if (source == CampusSource.grades && entries.isNotEmpty)
        _gradeSummary(entries, terms),
      if (source == CampusSource.schedule && data != null) ...[
        _weekSchedule(data),
        if ((_selectedSchedule ?? data).notes.isNotEmpty)
          JournalGroupedCard(title: '课表备注', children: [
            for (final note in (_selectedSchedule ?? data).notes)
              JournalGroupTile(title: note, showChevron: false),
          ]),
      ],
      if (entries.isNotEmpty && source == CampusSource.classrooms)
        ..._classroomGroups(entries)
      else if (entries.isNotEmpty)
        JournalGroupedCard(children: [
          for (final entry in entries)
            _entry(entry, source == CampusSource.grades)
        ]),
      if (source == CampusSource.physics &&
          data != null &&
          data.notes.isNotEmpty)
        JournalGroupedCard(title: '实验选课配额', children: [
          for (final note in data.notes)
            JournalGroupTile(title: note, showChevron: false),
        ]),
      if ((data?.meetings.isEmpty ?? true) &&
          entries.isEmpty &&
          !store.isRefreshing(source))
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(data == null ? '暂无本机记录' : '学校暂未返回记录',
                style: Journal.of(context).metadata)),
    ];
  }

  Widget _gradeSummary(List<CampusEntry> entries, List<String> terms) {
    final point = CampusDataset(entries: entries).weightedGradePoint;
    var total = 0.0, weighted = 0.0, earned = 0.0;
    for (final entry in entries) {
      final credit = double.tryParse(entry.details['学分'] ?? '');
      if (credit == null || !credit.isFinite || credit <= 0) continue;
      final mark = double.tryParse(entry.subtitle);
      if (mark != null && mark.isFinite && mark >= 0 && mark <= 100) {
        total += credit;
        weighted += mark * credit;
      }
      if ((mark != null && mark >= 60 && mark <= 100) ||
          const {'及格', '合格', '中等', '良好', '优秀', '通过'}.contains(entry.subtitle)) {
        earned += credit;
      }
    }
    return JournalGroupedCard(children: [
      if (terms.isNotEmpty)
        JournalGroupTile(
          title: '学期',
          trailingText: _gradeSemester ?? '全部学期',
          onTap: () async {
            final value = await _choose(
                '选择学期', ['', ...terms], (term) => term.isEmpty ? '全部学期' : term);
            if (value != null && mounted) {
              setState(() => _gradeSemester = value.isEmpty ? null : value);
            }
          },
        ),
      if (point != null)
        JournalGroupTile(
            title: '学分加权平均绩点', trailingText: point.toStringAsFixed(2)),
      if (total > 0)
        JournalGroupTile(
            title: '学分加权均分',
            trailingText: (weighted / total).toStringAsFixed(2)),
      JournalGroupTile(title: '已修学分', trailingText: earned.toStringAsFixed(1)),
    ]);
  }

  Widget _weekSchedule(CampusDataset current) {
    final schedule = _selectedSchedule ?? current;
    final date = DateTime.now();
    final experiments = schedule == current
        ? store.events.where((entry) => entry.eventKind == CampusEventKind.phy)
        : const <CampusEntry>[];
    final maxWeek = [
      1,
      for (final meeting in schedule.meetings) ...meeting.weeks,
      for (final event in experiments)
        if (event.startAt case final start?)
          if (schedule.weekAt(start) case final week?) week,
    ].reduce((a, b) => a > b ? a : b);
    final week =
        (_scheduleWeek ?? schedule.weekAt(date) ?? 1).clamp(1, maxWeek);
    const days = [7, 1, 2, 3, 4, 5, 6];
    return JournalGroupedCard(children: [
      if (current.semesters.isNotEmpty)
        JournalGroupTile(
          title: '学期',
          trailingText: _selectedScheduleSemester ?? current.semester ?? '当前学期',
          onTap: () async {
            final value =
                await _choose('选择学期', current.semesters, (term) => term);
            if (value == null || !mounted) return;
            final epoch = store.campusBindingEpoch;
            try {
              final data = await store.scheduleForSemester(value);
              if (data == null ||
                  !mounted ||
                  epoch != store.campusBindingEpoch) {
                return;
              }
              setState(() {
                _selectedSchedule = value == current.semester ? null : data;
                _selectedScheduleSemester = value;
                _scheduleWeek = null;
              });
            } on Object {
              if (mounted) showJournalMessage(context, '学期课表暂时无法加载');
            }
          },
        ),
      _number('课表周次', week, maxWeek, (value) => _scheduleWeek = value),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final day in days)
              SizedBox(
                width: MediaQuery.textScalerOf(context)
                    .scale(112)
                    .clamp(112, 180)
                    .toDouble(),
                child: Column(
                  children: [
                    JournalGroupTile(title: '周${'一二三四五六日'[day - 1]}'),
                    for (final meeting in schedule.meetings.where((row) =>
                        row.weekday == day && row.weeks.contains(week)))
                      JournalGroupTile(
                        title: meeting.title,
                        subtitle:
                            '第 ${meeting.firstPeriod}–${meeting.lastPeriod} 节 · ${meeting.room}',
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: Text(meeting.title),
                            content: Text([
                              '第 ${meeting.firstPeriod}–${meeting.lastPeriod} 节',
                              meeting.room,
                              meeting.teacher,
                            ].where((line) => line.isNotEmpty).join('\n')),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(dialogContext),
                                  child: const Text('关闭')),
                            ],
                          ),
                        ),
                      ),
                    for (final event in experiments)
                      if (event.startAt case final start?)
                        if (schedule.weekAt(start) == week &&
                            BeijingTime.wallClock(start).weekday == day)
                          _entry(event, false),
                  ],
                ),
              ),
          ],
        ),
      ),
    ]);
  }

  List<Widget> _classroomGroups(List<CampusEntry> entries) {
    final groups = <String, List<String>>{};
    for (final entry in entries) {
      final building = entry.details['教学楼'] ?? '其他教室';
      (groups[building] ??= []).add(entry.title);
    }
    return [
      for (final group in groups.entries)
        JournalGroupedCard(title: group.key, children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final room in group.value) Chip(label: Text(room))
              ],
            ),
          ),
        ]),
    ];
  }

  Widget _entry(CampusEntry entry, bool grade) => JournalGroupTile(
        title: entry.title,
        subtitle: [
          entry.subtitle,
          if (entry.alertAt case final instant?) _stamp(instant),
          if (entry.details['类别'] case final category?) category,
          if (entry.completed) '已提交'
        ].where((text) => text.isNotEmpty).join(' · '),
        onTap: () => _details(entry, grade),
      );

  Widget _number(String label, int value, int max, void Function(int) update) =>
      JournalGroupTile(
          title: label,
          trailingText: '$value',
          onTap: () async {
            final next = await _choose(label,
                List.generate(max, (index) => index + 1), (value) => '$value');
            if (next != null && mounted) setState(() => update(next));
          });
}

class _CampusLoginDialog extends StatefulWidget {
  const _CampusLoginDialog({required this.store});
  final CampusStore store;

  @override
  State<_CampusLoginDialog> createState() => _CampusLoginDialogState();
}

class _CampusLoginDialogState extends State<_CampusLoginDialog> {
  final _id = TextEditingController();
  final _password = TextEditingController();
  final _captcha = TextEditingController();
  bool _working = false;

  @override
  void dispose() {
    _id.dispose();
    _password.dispose();
    _captcha.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_id.text.trim().isEmpty || _password.text.isEmpty) return;
    setState(() => _working = true);
    final ok = await widget.store
        .signIn(_id.text.trim(), _password.text, captchaText: _captcha.text);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      _captcha.clear();
      setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return PopScope(
        canPop: !_working,
        child: AlertDialog(
          title: Text(store.isBound ? '重新验证校园账号' : '绑定校园账号'),
          scrollable: true,
          content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(_CampusScreenState._gatewayDisclosure),
                TextField(
                    controller: _id,
                    enabled: !_working,
                    decoration: const InputDecoration(labelText: '校园学号')),
                TextField(
                    controller: _password,
                    enabled: !_working,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: '统一认证密码')),
                if (store.captcha case final picture?) ...[
                  Image.memory(picture,
                      height: 52,
                      errorBuilder: (_, __, ___) => const Text('图形验证码读取失败')),
                  TextField(
                      controller: _captcha,
                      enabled: !_working,
                      decoration: const InputDecoration(labelText: '图形验证码')),
                ],
                if (store.loginIssue case final message?) Text(message),
              ]),
          actions: [
            TextButton(
                onPressed: _working ? null : () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                onPressed: _working ? null : _submit,
                child: Text(_working ? '正在验证' : '验证账号')),
          ],
        ));
  }
}
