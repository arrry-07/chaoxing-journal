import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_version.dart';
import '../app/journal.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';

class OpenSourceScreen extends StatelessWidget {
  const OpenSourceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('开源许可'),
      ),
      body: ListView(
        padding: JournalLayout.subpagePadding(context),
        children: [
          JournalGroupedCard(
            title: '应用与查询参考',
            children: [
              _licenseTile(
                context,
                'HY / study_assistant',
                '应用基础 · MIT 许可证',
                'assets/licenses/HY.txt',
              ),
              _licenseTile(
                context,
                'xuexitong-cli',
                '课程班级与正式作业查询参考 · MIT 许可证',
                'assets/licenses/xuexitong-cli.txt',
              ),
              _licenseTile(
                context,
                'lpinyin',
                '中文课程与作业名称拼音排序 · BSD 2-Clause 许可证',
                'assets/licenses/lpinyin.txt',
              ),
              _licenseTile(context, 'CSUSTKit', '长沙理工校园服务协议参考 · MIT 许可证',
                  'assets/licenses/CSUSTKit.txt'),
              _licenseTile(context, 'CSUSTPlanet', '校园服务交互参考 · MIT 许可证',
                  'assets/licenses/CSUSTPlanet.txt'),
              _licenseTile(context, 'fast_gbk', '校内网课文本解码 · BSD 3-Clause 许可证',
                  'assets/licenses/fast_gbk.txt'),
              _licenseTile(context, 'html', '校园页面结构解析 · BSD 3-Clause 许可证',
                  'assets/licenses/html.txt'),
            ],
          ),
          const SizedBox(height: 14),
          const JournalGroupedCard(
            title: '字体与基础组件',
            children: [
              JournalGroupTile(
                title: '霞鹜文楷 · LXGW WenKai Screen',
                subtitle: '全应用字体 · SIL OFL 1.1；原文见完整声明',
              ),
              JournalGroupTile(
                title: 'Flutter 与第三方组件',
                subtitle: '界面、网络访问、安全存储及通知等能力',
              ),
            ],
          ),
          const SizedBox(height: 16),
          JournalSecondaryButton(
            label: '完整依赖与原始许可',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LicensePage(
                  applicationName: '学习通课业手记',
                  applicationVersion: AppVersion.name,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '保留各开源项目的版权与许可声明。',
              style: journal.metaCompact,
            ),
          ),
        ],
      ),
    );
  }

  Widget _licenseTile(
    BuildContext context,
    String name,
    String purpose,
    String asset,
  ) =>
      JournalGroupTile(
        title: name,
        subtitle: purpose,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (routeContext) {
              final journal = Journal.of(routeContext);
              return Scaffold(
                backgroundColor: journal.paper,
                appBar: AppBar(
                  backgroundColor: journal.paper,
                  leading: IconButton(
                    tooltip: '返回',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(routeContext).maybePop(),
                  ),
                  title: Text(name),
                ),
                body: FutureBuilder<String>(
                  future: rootBundle.loadString(asset),
                  builder: (builderContext, s) {
                    if (s.hasError) {
                      return ListView(
                        padding: JournalLayout.subpagePadding(builderContext),
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: JournalGroupedCard(
                              backgroundColor: journal.berryBg,
                              padding: const EdgeInsets.all(16),
                              children: [
                                Text(
                                  '未能读取许可证全文，请稍后重试或前往「完整依赖与原始许可」查看。',
                                  style: journal.metadata
                                      .copyWith(color: journal.berry),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    if (!s.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return ListView(
                      padding: JournalLayout.subpagePadding(builderContext),
                      children: [
                        JournalGroupedCard(
                          padding: const EdgeInsets.all(16),
                          children: [
                            SelectableText(
                              s.data!,
                              style:
                                  journal.metadata.copyWith(color: journal.ink),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
}
