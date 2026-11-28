import 'package:flutter/material.dart';

import '../app/journal.dart';
import 'widgets/journal_grouped_card.dart';

enum AgreementKind {
  service('服务协议'),
  privacy('隐私协议');

  const AgreementKind(this.title);
  final String title;
}

/// In-app reading content follows the current storage and network behavior.
class AgreementScreen extends StatelessWidget {
  const AgreementScreen({super.key, required this.kind});

  final AgreementKind kind;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final sections = kind == AgreementKind.service ? _service : _privacy;
    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        title: Text(kind.title),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          16,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            Semantics(
              header: true,
              child: JournalGroupedCard(
                title: sections[i].$1,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                children: [
                  SelectableText(
                    sections[i].$2,
                    style: journal.metadata.copyWith(
                      color: journal.ink,
                      fontSize: 14.5,
                      height: 1.7,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

const _service = [
  (
    '服务说明',
    '学习通课业手记用于同步和查看你有权访问的学习通课程作业、截止时间与提交状态，并提供本机提醒。应用由项目维护者提供，不是学习通官方应用，不会代交作业。请使用你本人的账号。'
  ),
  (
    '登录与读取',
    '登录及同步会直接连接超星学习通，发送身份凭据、会话信息及读取所需参数，不经过维护者中转服务器。学习通的网络、权限与接口变化可能导致读取失败、记录缺失或需要安全验证。'
  ),
  (
    '作业与提醒',
    '离线时可能显示上次保存的记录。截止时间或提交状态待确认、部分课程读取失败时，请查看同步结果并以学习通原页面为准。提醒依赖通知权限及系统运行条件，不能保证每次准时投递；请自行核对重要截止时间。隐藏和取消关注只改变本机显示、统计与提醒，不修改学习通服务器中的作业。'
  ),
  (
    '记录与退出',
    '账号密码保存在本机安全存储，课程作业等记录保存在本机偏好文件。切换账号会在本机备份原账号记录，再隔离加载目标账号记录。退出登录会清理保存的登录信息、本机课程作业、隐藏状态、课程关注、提醒规则、同步记录及所有账号切换备份，并更新本机通知及小组件；不会删除学习通服务器上的数据。卸载或清除应用数据可能丢失本机记录；应用内提供的加密备份仅补入部分本机课业与手记数据，不包含登录凭据与本地文件关联。'
  ),
  (
    '更新与反馈',
    '手动检查更新会访问更新清单、GitHub Release 及安装包托管地址；可用安装包下载、校验后交由系统确认安装。升级需兼容现有包名和签名。应用内直发反馈需由你核对完整预览后主动提交，提交内容会直接发送至维护者托管的 Supabase 数据库入库，并在入库后异步触发后台通知推送至维护者飞书群；入库与飞书通知相互独立，通知失败时维护者仍可在后台查看已入库记录。直发仅接收反馈类型、问题描述、复现步骤、可选联系方式、回执号、应用版本、构建号、系统平台与系统版本及随机防重复提交键，不读取学习通账号、凭据、Cookie 或课程作业数据。复制反馈不会自动发送；邮件反馈只打开系统邮件客户端中的草稿，由你确认收件人和内容后发送；打开外部反馈页面并主动提交后，内容由对应站点处理。提交或导出前请先移除姓名、学号、密码、Cookie 和带签名的作业链接。'
  ),
];

const _privacy = [
  (
    '账号与本机记录',
    '学习通账号、密码、显示名和头像地址通过 flutter_secure_storage 保存在本机安全存储，Android 使用加密 SharedPreferences。课程及班级标识、作业标题、状态、截止时间、原始链接、隐藏状态、关注、提醒和同步记录保存在本机偏好文件，这些记录不属于账号密码安全存储，不能视为全部加密。'
  ),
  (
    '登录、同步与验证',
    '登录及同步直接请求超星学习通，需要向对方发送账号密码或会话 Cookie，以及课程、班级和作业读取参数。会话 Cookie 由客户端在内存维护；应用内安全验证页面会交换所需会话信息。头像可能从超星头像服务或其 CDN 联网加载。维护者没有中转这些登录和同步请求。'
  ),
  (
    '其他联网与可见信息',
    '手动检查或下载更新会访问更新清单、GitHub Release API 及安装包托管地址。打开源码、反馈和作业网页后，浏览器或目标应用会访问对应站点，适用其数据处理方式，可能需要另行登录。当你主动提交应用内直发反馈时，客户端会直接请求托管的 Supabase 服务写入记录，并在入库后由后台异步通知推送至维护者飞书群（入库与通知分阶段运行）；上传内容仅包含回执号、反馈类型、问题描述、复现步骤、自愿填写的可选联系方式（仅用于维护者回访，会随反馈进入后台与维护者飞书群）、应用版本、构建号、平台、系统版本及随机防重复提交键，维护者仅在受控后台与飞书群内接收，公开台账不含联系方式与原始正文。通过邮件反馈会把你填写的内容、应用和系统版本交给设备邮件客户端及所选收件邮箱；应用不会自动发送。联网服务和网关可接收 IP（直发限流仅短期保留不可逆哈希分桶）、必要请求头及参数。故障定位中存在调试输出，因此不能承诺零日志或完全不上传数据。'
  ),
  (
    '通知、小组件与剪贴板',
    '本机通知及桌面小组件会保存或展示必要的作业标题、课程、截止提示，可能出现在桌面或锁屏。主动复制反馈会将你填写的描述、应用及系统版本写入剪贴板；主动复制链接会写入完整链接。邮件入口只创建系统邮件草稿，由你在邮件客户端确认发送。带签名链接仅应在本人设备使用。'
  ),
  (
    '清理与保护边界',
    '切换账号会将原账号的记录及设置备份到本机偏好文件，再按账号隔离加载记录；重新登录原账号时可恢复该账号备份。退出登录清理保存的凭据、本机课程作业、隐藏和关注、提醒规则、同步记录、仓库损坏备份及所有账号切换备份（含其他账号），并更新本机通知和小组件，不删除学习通服务器数据。清除应用数据或卸载也可能丢失本机记录。设备解锁、Root、恶意软件与系统备份可能改变保护边界；安全存储并非绝对安全保证。系统备份不能作为已验证的完整迁移或恢复能力。'
  ),
  (
    '反馈前检查',
    '请勿在反馈中包含手机号、学号、姓名、密码、Cookie、令牌、课程或作业名称、课程班级个人标识、带签名的完整链接或未脱敏截图；可选联系方式请仅提供用于回访的最小联系途径，回访完成或按留存策略清理时会删除不再需要的联系数据。应用内直发仅在你核对预览并主动提交后才上传至 Supabase 并在入库后通知维护者；邮件仅创建本机草稿，公开反馈站点与附件在主动提交后可能被其他人查看。'
  ),
];
