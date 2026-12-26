# 功能与路由地图（Feature Map）

> 路由真源：`study_assistant-1.1.0/local_app/lib/src/navigation/app_router.dart`（源码前缀 `lib/src/features/`）。模块边界见 [ARCHITECTURE.md](../architecture/ARCHITECTURE.md)，验证门禁见 [VALIDATION.md](VALIDATION.md)。

## 一级 Tab（ShellRoute）
- `/assignments` → `assignment_list_screen.dart`（首页课业列表与筛选/排序）
- `/calendar` → `calendar_screen.dart`（月/周课业日历）
- `/stats` → `stats_screen.dart`（完成率与课程统计）
- `/profile` → `profile_screen.dart`（个人中心与设置总入口）

## 认证与校园服务
- `/login` → `login_screen.dart`（学习通登录与重认证 `?reauth=1`）
- `/campus` + 6 子路径（`/campus/schedule`、`/campus/grades`、`/campus/exams`、`/campus/physics-lab`、`/campus/mooc`、`/campus/classrooms`）→ `campus_screen.dart`

## 课业、待办、计划与课程
- `/assignments/:id` → `assignment_detail_screen.dart`；`/personal/:id` → `personal_work_screen.dart`
- `/agenda` → `manual_agenda_screen.dart`；`/assignments/manual/:id` → `manual_entry_detail_screen.dart`；`/assignments/new`、`/assignments/manual/:id/edit`、`/calendar/new` → `manual_entry_editor_screen.dart`
- `/plan` → `daily_plan_screen.dart`；`/courses` → `course_list_screen.dart`；`/course-hub` → `course_study_hub_screen.dart`

## 同步、提醒、备份与设置
- `/sync` → `sync_status_screen.dart`；`/settings/cloud-sync` → `cloud_sync_screen.dart`；`/reminders`（`/reminder-health` 重定向）→ `reminder_settings_screen.dart`；`/reminder-history` → `reminder_history_screen.dart`；`/reminder-status/:kind/:id` → `reminder_status_screen.dart`
- `/backup` → `backup_screen.dart`；`/records` → `local_records_screen.dart`；`/profile/records` → `profile_records_screen.dart`；`/changes` → `assignment_changes_screen.dart`；`/terms` → `term_archives_screen.dart`
- `/profile/display` → `display_settings_screen.dart`；`/help` → `help_feedback_screen.dart`；`/open-source` → `open_source_screen.dart`

## 命令式弹窗、调试与快速自验
- 命令式入口：`AgreementScreen`（`agreement_screen.dart`）、`UpdateDialog`（`widgets/update_dialog.dart`）；调试/演示路由：`/debug/gallery`（`debug/component_gallery_screen.dart`）
- 快速自验：金样基线 `test/goldens/page_baselines_golden_test.dart`；MuMu `orca emulator ax` 遇 `uiautomator` 拼写报错时回退 `adb exec-out cat /sdcard/window_dump.xml`。
