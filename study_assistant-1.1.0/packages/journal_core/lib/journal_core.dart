/// 学习通课业手记纯 Dart 领域核心包（零 Flutter / 插件依赖）。
///
/// 调用方必须遵守的核心不变量：
/// 1. 时间信任禁止提升：仅展示用时间范围（如考试区间文案）严禁写回可信截止时间、日历、提醒或备份；
///    官方可信截止到达后接管当前投影，但保留用户手动值以供主动清除。
/// 2. 未知截止 ≠ 无截止：读取失败或截止时间未知必须保留独立未确认语义，严禁折叠为无截止或零作业。
/// 3. FB-005 首页双向排序：已确认逾期课业在升序与降序时间排序中均必须始终置底。
/// 4. 统一北京时间壁钟语义：日界、自然日差与考试壁钟换算统一通过本包 `beijing_time` / `exam_wall_time`
///    与显式注入时钟计算，禁止在纯领域层引入宿主本地时区假设。
library;

export 'src/config/build_env_config.dart';
export 'src/models/account_identity.dart';
export 'src/models/ai_practice_entry.dart';
export 'src/models/app_deep_links.dart';
export 'src/models/assignment.dart';
export 'src/models/assignment_change.dart';
export 'src/models/assignment_sync_progress.dart';
export 'src/models/background_check_settings.dart';
export 'src/models/backup_snapshot.dart';
export 'src/models/beijing_time.dart';
export 'src/models/campus/campus_data.dart';
export 'src/models/checkpoint_recovery_copy.dart';
export 'src/models/cloud_sync_state.dart';
export 'src/models/course.dart';
export 'src/models/course_chapter_progress.dart';
export 'src/models/course_notice.dart';
export 'src/models/course_term_preferences.dart';
export 'src/models/deadline_channel_ids.dart';
export 'src/models/display_preferences.dart';
export 'src/models/exam_info.dart';
export 'src/models/home_filters.dart';
export 'src/models/json_field_reader.dart';
export 'src/models/local_coursework_state.dart';
export 'src/models/manual_attachment.dart';
export 'src/models/manual_entry_hash.dart';
export 'src/models/personal_workspace.dart';
export 'src/models/pinned_assignments.dart';
export 'src/models/reminder_frequency_preset.dart';
export 'src/models/reminder_history.dart';
export 'src/models/reminder_rule_limits.dart';
export 'src/models/study_notebook.dart';
export 'src/models/sync_evidence_probes.dart';
export 'src/models/sync_report.dart';
export 'src/models/sync_scope.dart';
export 'src/models/sync_timing_summary.dart';
export 'src/models/sync_watermark_state.dart';
export 'src/models/widget_snapshot.dart';
export 'src/services/account_identity.dart';
export 'src/services/assignment_grouping.dart';
export 'src/services/assignment_personal_state_coordinator.dart';
export 'src/services/assignment_query.dart';
export 'src/services/assignment_reminder_coordinator.dart';
export 'src/services/assignment_reminder_planner.dart';
export 'src/services/assignment_session_coordinator.dart';
export 'src/services/assignment_statistics.dart';
export 'src/services/assignment_web_link.dart';
export 'src/services/calendar_day_workload.dart';
export 'src/services/cloud_sync_crypto.dart';
export 'src/services/course_term_catalog.dart';
export 'src/services/coursework_deadline.dart';
export 'src/services/daily_summary.dart';
export 'src/services/daytime_check_policy.dart';
export 'src/services/deadline_quiet_hours_policy.dart';
export 'src/services/deadline_urgency_policy.dart';
export 'src/services/exam_schedule_presentation.dart';
export 'src/services/exam_wall_time.dart';
export 'src/services/feedback_report.dart';
export 'src/services/home_course_filter.dart';
export 'src/services/home_manual_timeline.dart';
export 'src/services/home_sync_presentation.dart';
export 'src/services/home_upcoming_exam.dart';
export 'src/services/local_record_query.dart';
export 'src/services/notification_schedule_policy.dart';
export 'src/services/privacy_redactor.dart';
export 'src/services/reminder_explanation.dart';
export 'src/services/reminder_health.dart';
export 'src/services/rule_planning_service.dart';
export 'src/services/sync_issue_presentation.dart';
export 'src/services/todo_copy_formatter.dart';
export 'src/text/chaoxing_html_text.dart';
export 'src/text/exam_notice_text.dart';
