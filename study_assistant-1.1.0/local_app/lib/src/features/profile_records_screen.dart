import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/journal.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/journal_grouped_card.dart';

class ProfileRecordsScreen extends StatelessWidget {
  const ProfileRecordsScreen({super.key, this.home, this.sync});

  final HomeCourseworkFeed? home;
  final SyncStatusFeed? sync;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final homeFeed = home ?? JournalScope.homeOf(context);
    final syncFeed = sync ?? JournalScope.syncOf(context);
    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(backgroundColor: journal.paper, title: const Text('学习记录')),
      body: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[
          homeFeed.listenable,
          syncFeed.listenable,
        ]),
        builder: (context, _) => ListView(
          padding: JournalLayout.subpagePadding(context),
          children: [
            JournalGroupedCard(
              dividerIndent: 52,
              children: [
                JournalGroupTile(
                  icon: Icons.inventory_2_rounded,
                  title: '学期归档',
                  subtitle: '保存与回看本机学期快照',
                  onTap: () => context.push('/terms'),
                ),
                JournalGroupTile(
                  icon: Icons.storage_rounded,
                  title: '本地记录',
                  subtitle: '${homeFeed.localRecordGroups.length} 项课业记录保存在本机',
                  onTap: () => context.push('/records'),
                ),
                JournalGroupTile(
                  icon: Icons.visibility_off_rounded,
                  title: '已隐藏作业',
                  subtitle:
                      '${homeFeed.hiddenCourseworkGroups.length} 项，可恢复到作业清单',
                  onTap: () => context.push('/records?status=hidden'),
                ),
                JournalGroupTile(
                  icon: Icons.history_rounded,
                  title: '作业变化',
                  subtitle: '${syncFeed.changes.length} 条最近变化',
                  onTap: () => context.push('/changes'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
