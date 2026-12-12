# 学习通课业手记

一款手账风格的学习通作业管理 Android 应用。把课程、作业、截止时间和本地提醒整理在一本暖纸色的手记里，使用霞鹜文楷、无框时间轴和课程手绘图案。

[![Flutter checks](https://github.com/arrry-07/chaoxing-journal/actions/workflows/flutter-checks.yml/badge.svg?branch=main)](https://github.com/arrry-07/chaoxing-journal/actions/workflows/flutter-checks.yml)
[![Release](https://img.shields.io/github/v/release/arrry-07/chaoxing-journal)](https://github.com/arrry-07/chaoxing-journal/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-243e34.svg)](LICENSE)

**[下载 Android 安装包：2.8.0+179](https://github.com/arrry-07/chaoxing-journal/releases/download/v2.8.0/chaoxing-journal-2.8.0.apk)** · [发布说明](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.8.0) · [安装与使用](docs/guides/安装与使用.md) · [反馈问题](https://github.com/arrry-07/chaoxing-journal/issues/new/choose) · [开发与贡献](CONTRIBUTING.md)

这是社区维护的第三方工具，与学习通官方没有隶属关系。作业作答与提交仍需在学习通完成。

当前正式版 **2.8.0（179）** 延续「纸墨·轻陶」浅深色手记界面与长列表流畅度，升级应用内更新弹窗阅读层级，集成长沙理工 7 项校园服务与 16 节周课表、待办与课业端到端加密云同步，并已完成多账号异常切号前向隔离恢复、登出围栏与四纯包/Pigeon 工程治理。已有恢复码与本机数据可直接覆盖保留。[安装与使用](docs/guides/安装与使用.md) · [版本记录](CHANGELOG.md)

## 功能

- **作业时间轴**：按北京时间用日期标题分隔作业，按所选时间或课程排序。非置顶条目的色条区分三天内和两周内的可信截止，不确定的日期和提交状态单独保留。
- **搜索、期限筛选与排序**：按作业标题或课程搜索，期限固定为“全部 / 未逾期 / 已逾期”；可按时间近到远、时间远到近或课程排序，中文拼音、英文和数字自然排序，并记住账号隔离偏好。
- **快速刷新与深度核对**：首页优先刷新本学期活跃课，复用近期已确认且列表信息未变的作业详情。支持单课刷新、深度核对本学期和全量扫描全部学期，部分成功和失败分别提示。
- **近期考试与快捷操作**：首页展示未来 14 天近期考试细条；右上角「更多」浮层可脱敏复制近 7 天待办，并保留同步详情入口。
- **白天后台检查与本地提醒**：检查可关闭，或选择每 4 小时和每 1 小时。默认每 4 小时在手机本地时间 08:00—次日 00:00 由 WorkManager 调度。早间截止作业可在前一晚 22:30 收到预警。
- **每日计划与个人记录**：安排作业日期和预计耗时，保存个人清单、备注、HTTPS资料链接及本机文件关联；规则规划可按预算预览候选，用户填写耗时并确认后才保存，个人完成与学习通提交状态分开。
- **提醒体检与每日摘要**：核对系统权限与通知数量，主动发送测试通知；可选的每日摘要默认关闭。
- **个人待办、考试与学期快照**：手动安排日程并接入日历与提醒，命名保存只读学期快照，回看作业、个人笔记和填写过的预计耗时。
- **课程、学期与本机记录**：按课程及班级管理关注范围；支持按当前学期优先同步、批量归档与往期召回，查看全部课程与本地记录，隐藏和恢复作业。隐藏不等于提交。
- **完成率统计**：以细环和清晰图例区分已完成、待完成、已逾期和提交未知，课程行使用低对比书本或文档描边图标。
- **考试来源合并**：同一场考试的正式记录和关联通知只计一项实际课业，原始来源数量与详情仍保留；整组隐藏/恢复，来源追溯可查看类型、状态和读取时间。

## 界面预览

以下截图取自应用当前版本的界面测试基准图（`study_assistant-1.1.0/local_app/test/goldens/pages/`），使用**合成样例数据**，不包含真实账号资料。它们用于说明布局，具体文案、数据与细节以当前安装版本为准。

| 首页 | 日历 | 长理校园服务 |
| --- | --- | --- |
| <img src="docs/images/home.png" alt="作业时间轴首页，合成数据" width="240"> | <img src="docs/images/calendar.png" alt="课业日历与当日议程，合成数据" width="240"> | <img src="docs/images/campus.png" alt="长沙理工校园服务，合成数据" width="240"> |

| 待办云同步 | 我的 | 深色主题 |
| --- | --- | --- |
| <img src="docs/images/cloud-sync.png" alt="待办加密云同步，合成数据" width="240"> | <img src="docs/images/profile.png" alt="个人页与设置，合成数据" width="240"> | <img src="docs/images/home-dark.png" alt="深色主题首页，合成数据" width="240"> |

## 下载安装

**当前正式包为 2.8.0（179）；已安装用户直接覆盖安装，勿先卸载。** 需要 Android 8.0 或以上，支持 ARM64 / x86_64。

1. [下载 chaoxing-journal-2.8.0.apk](https://github.com/arrry-07/chaoxing-journal/releases/download/v2.8.0/chaoxing-journal-2.8.0.apk)。发布说明及校验文件见 [2.8.0 发布页](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.8.0)。
2. 按[安装指南](docs/guides/安装与使用.md#下载安装)核对 SHA-256，在手机上打开 APK 并按系统提示安装。
3. 使用自己的学习通账号登录并等待自动同步。遇到验证提示时按应用指引处理。

<details>
<summary>已经安装：如何升级到 2.8.0？</summary>

打开「我的 → 检查更新」，或从上方 GitHub 发布页下载安装包，核对 SHA-256 后直接覆盖安装。稳定与手动通道的当前版本见[工程状态](docs/ai-workflow/PROJECT_STATE.md)。

</details>

正式包使用 `com.example.studyassistant.journal` 包名，是非 debuggable 的 Release 构建，但证书沿用维护者既有的 Android Debug 体验证书（证书主题仍为 Android Debug）；这不是生产或应用商店签名。**升级直接覆盖安装，勿先卸载**；自行编译的 Debug 包默认使用本机 debug keystore，不能保证与体验包签名相同。支持在“我的 → 加密备份与恢复”导出本机课业备份；不导出登录凭据、签名链接和说明正文。2.8.0 继续沿用既有包名与体验证书。

## 使用边界

- 登录与同步直接连接学习通，账号凭据保存在本机安全存储。课程作业记录保存在本机偏好文件。待办云同步和意见反馈由用户主动开启或提交，分别按对应范围联网。[隐私与安全](docs/guides/隐私与安全.md)
- 读取失败不代表没有作业，“提交未知”不代表未交或过期。重要截止和提交结果请核对学习通原页面。
- 学习通作业后台检查由 Android WorkManager 和一次性任务链执行，08:00 只是目标而非准点承诺；系统省电、强行停止、厂商后台限制和网络状态仍可能延迟或跳过。通知监听默认关闭，必须由用户授予系统通知使用权；通知投递另受通知权限和渠道设置影响。个人待办、手动考试与每日摘要沿用原规则，不受学习通作业白天窗口限制。
- 「我的 → 检查更新」并行检查 Gitee 手动清单和 GitHub 正式 Release，支持应用内下载与后台收起。安装前校验 SHA-256、包名、签名和版本，再由 Android 确认安装。首次安装请从 Releases 下载。[更新渠道指南](docs/guides/更新渠道与国内分发.md)
- Android 是当前交付目标；仓库保留 iOS 工程，但尚未完成 iOS 构建验收。

## 本地开发

主应用位于 [`study_assistant-1.1.0/local_app`](study_assistant-1.1.0/local_app)。当前验证环境为 Flutter **3.44.9** / Dart **3.12.2**、JDK **17**、Android SDK **36**。

```sh
git clone https://github.com/arrry-07/chaoxing-journal.git
cd chaoxing-journal/study_assistant-1.1.0/local_app
flutter pub get --enforce-lockfile
dart analyze lib test
flutter test --no-pub
flutter build apk --debug --no-pub --target-platform android-arm64,android-x64
```

依赖由 `pubspec.lock` 固定；SDK 路径与签名配置由开发者在本机准备。正式 release 构建需要私有签名配置，不提供默认正式密钥。环境、目录职责、参考测试和提交要求见[开发指南](docs/guides/开发与贡献.md)。

## 仓库结构

```text
.github/                       CI、Issue 表单与 PR 模板
study_assistant-1.1.0/
  local_app/                   Flutter 应用、领域控制器、Pigeon 桥、Android/iOS 工程与测试
  packages/                    4 个零 Flutter 纯 Dart 包（journal_core / chaoxing_client / campus_client / journal_data）
references/xuexitong-cli/      固定版本的只读接口参考
docs/adr/                      跨版本架构决策记录（ADR-0001–0012）
docs/architecture/             系统架构图、数据流图与 SQLite ERD 导航
docs/guides/                   使用、开发、界面规范、隐私与分发指南
docs/images/                   合成数据的界面预览
docs/archive/                  历史验收与实施资料
```

当前工程基线见[项目状态](docs/ai-workflow/PROJECT_STATE.md)，最近两版证据见[验收导航](docs/验收.md)，开发按[文档路由](docs/README.md)查阅。本地安装包、设备截图、工具输出与签名材料不进入 Git 源码历史。

## 反馈与贡献

欢迎通过 [Issues](https://github.com/arrry-07/chaoxing-journal/issues/new/choose) 提交可复现的问题或功能建议。请提供应用版本、Android 版本和操作步骤，先去除账号、Cookie、个人资料及截图中的身份信息。

开发贡献请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)，安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 来源与许可

- 应用基于 [mshzy/study_assistant](https://github.com/mshzy/study_assistant) v1.1.0 二次开发，保留 HY 的原始 [MIT 许可证](LICENSE)。
- 学习通接口查询参考 [DanMo661/xuexitong-cli](https://github.com/DanMo661/xuexitong-cli/commit/74b843ad4a3439a6ee5ba33f6a3288d9be6ed990)，本仓库保留[参考代码与 MIT 许可](references/xuexitong-cli/LICENSE)。
- 字体使用 [LXGW WenKai Screen](https://github.com/lxgw/LxgwWenKai-Screen)，遵循 [SIL OFL 1.1](study_assistant-1.1.0/local_app/assets/type/OFL-WenKai.txt)，保留[字体来源与校验信息](study_assistant-1.1.0/local_app/assets/type/README.md)。
- 中文名称排序使用锁定 `lpinyin 2.0.3`，遵循 BSD 2-Clause 许可，声明文本见 [`lpinyin.txt`](study_assistant-1.1.0/local_app/assets/licenses/lpinyin.txt)。
- 端到端加密云同步与加密备份兼容验证使用锁定 `cryptography` 2.9.0（来自 [pub.dev](https://pub.dev/packages/cryptography/versions/2.9.0)，遵循 Apache License 2.0，声明文本见 [`cryptography.txt`](study_assistant-1.1.0/local_app/assets/licenses/cryptography.txt)），用于待办与课业设置云同步密钥派生/加解密及测试进程中与 Android `BackupCrypto` 的 PBKDF2/AES-GCM 往返校验。

本仓库的 MIT 许可不替代第三方组件各自的许可。Dart 依赖及版本见 [pubspec.yaml](study_assistant-1.1.0/local_app/pubspec.yaml) 与 [pubspec.lock](study_assistant-1.1.0/pubspec.lock)。
