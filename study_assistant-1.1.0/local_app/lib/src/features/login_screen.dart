import 'package:flutter/material.dart';
import '../app/journal.dart';
import '../app/app_deep_links.dart';
import 'package:go_router/go_router.dart';

import '../services/assignment_store.dart';
import 'agreement_screen.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_feature_card.dart';
import 'widgets/journal_grouped_card.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.store,
    this.returnTo,
    this.campusAvailable = false,
  });

  final AssignmentStore store;
  final String? returnTo;
  final bool campusAvailable;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _chaoxingAccount = TextEditingController();
  final _chaoxingPassword = TextEditingController();
  bool _accepted = false;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _chaoxingAccount.dispose();
    _chaoxingPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final journal = Journal.of(context);
        final horizontalPadding =
            MediaQuery.sizeOf(context).width < 360 ? 20.0 : 32.0;
        final canLogin = _chaoxingAccount.text.trim().isNotEmpty &&
            _chaoxingPassword.text.isNotEmpty &&
            _accepted &&
            !widget.store.isLoading;

        return Scaffold(
          backgroundColor: journal.paper,
          body: SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                40,
                horizontalPadding,
                28,
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: journal.sage,
                      borderRadius: JournalRadius.mdBorder,
                      border: Border.all(
                        color: journal.sageBorder,
                        width: 0.9,
                      ),
                    ),
                    child: Icon(
                      Icons.menu_book_rounded,
                      size: 24,
                      color: journal.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '学习通登录',
                  style: journal.tabTitle,
                ),
                const SizedBox(height: 6),
                Text(
                  '使用学习通账号同步课程作业和截止时间。',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: journal.muted,
                      ),
                ),
                const SizedBox(height: 22),
                JournalGroupedCard(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _ChaoxingForm(
                          account: _chaoxingAccount,
                          password: _chaoxingPassword,
                          obscurePassword: _obscurePassword,
                          onTogglePassword: () => setState(
                              () => _obscurePassword = !_obscurePassword),
                          onChanged: () => setState(() {}),
                        ),
                        if (widget.store.error != null) ...[
                          const SizedBox(height: 14),
                          _LoginErrorCard(message: widget.store.error!),
                        ],
                        const SizedBox(height: 16),
                        JournalPrimaryButton(
                          label: '登录学习通',
                          loading: widget.store.isLoading,
                          onPressed: canLogin ? _login : null,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _AgreementPanel(
                  accepted: _accepted,
                  enabled: !widget.store.isLoading,
                  onChanged: (value) => setState(() => _accepted = value),
                  onOpen: (kind) => Navigator.of(context, rootNavigator: true)
                      .push(MaterialPageRoute<void>(
                    builder: (_) => AgreementScreen(kind: kind),
                  )),
                ),
                if (widget.campusAvailable) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: Divider(
                          height: 1,
                          thickness: 0.8,
                          color: journal.rule,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '或免登录使用',
                          style: journal.caption.copyWith(
                            color: journal.subtle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Divider(
                          height: 1,
                          thickness: 0.8,
                          color: journal.rule,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  JournalFeatureCard(
                    icon: Icons.school_rounded,
                    title: '长沙理工校园服务',
                    subtitle: '无需登录学习通 · 直接查课表、成绩与电量',
                    onTap: widget.store.isLoading
                        ? null
                        : () => context.push('/campus'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _login() async {
    await widget.store.loginChaoxing(
      account: _chaoxingAccount.text,
      password: _chaoxingPassword.text,
      agreementAccepted: _accepted,
    );
    if (!mounted) return;
    if (widget.store.isAuthenticated && widget.store.error == null) {
      context.go(loginSuccessLocation(widget.returnTo));
    }
  }
}

class _AgreementPanel extends StatelessWidget {
  const _AgreementPanel({
    required this.accepted,
    required this.enabled,
    required this.onChanged,
    required this.onOpen,
  });

  final bool accepted;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final ValueChanged<AgreementKind> onOpen;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              container: true,
              child: Checkbox(
                value: accepted,
                semanticLabel: '我已阅读并同意服务协议和隐私协议',
                materialTapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
                shape: const CircleBorder(),
                checkColor: journal.onPrimaryFill,
                fillColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected)
                        ? journal.primaryFill
                        : Colors.transparent),
                side: BorderSide(
                  color: journal.muted,
                  width: 1.5,
                ),
                onChanged:
                    enabled ? (value) => onChanged(value ?? false) : null,
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 0,
                runSpacing: 0,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InkWell(
                    borderRadius: JournalRadius.xsBorder,
                    onTap: enabled ? () => onChanged(!accepted) : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 13.5,
                      ),
                      child: Text(
                        '我已阅读并同意',
                        style: journal.metadata.copyWith(
                          color: journal.ink,
                          fontWeight: FontWeight.w500,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                  _link(context, AgreementKind.service),
                  _link(context, AgreementKind.privacy),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(50, 0, 4, 0),
          child: Text(
            '课程与作业数据保存在本机。',
            style: journal.dayHeading.copyWith(
              color: journal.muted,
              fontWeight: FontWeight.w400,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _link(BuildContext context, AgreementKind kind) => Semantics(
        container: true,
        button: true,
        link: true,
        label: '查看《${kind.title}》',
        onTap: enabled ? () => onOpen(kind) : null,
        child: ExcludeSemantics(
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Journal.of(context).ink,
              minimumSize: const Size(48, 48),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
              textStyle: Journal.of(context).metadata.copyWith(
                    color: Journal.of(context).ink,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                    decoration: TextDecoration.underline,
                    decorationColor: Journal.of(context).muted,
                    decorationThickness: 1,
                  ),
            ),
            onPressed: enabled ? () => onOpen(kind) : null,
            child: Text('《${kind.title}》'),
          ),
        ),
      );
}

class _LoginErrorCard extends StatelessWidget {
  const _LoginErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(
          color: journal.berryBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: journal.berryBorder,
            width: 0.8,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: journal.berry,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: journal.metadata.copyWith(color: journal.berry),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChaoxingForm extends StatelessWidget {
  const _ChaoxingForm({
    required this.account,
    required this.password,
    required this.obscurePassword,
    required this.onTogglePassword,
    required this.onChanged,
  });

  final TextEditingController account;
  final TextEditingController password;
  final bool obscurePassword;
  final VoidCallback onTogglePassword;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return AutofillGroup(
      child: Column(
        children: [
          TextField(
            controller: account,
            onChanged: (_) => onChanged(),
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: _fieldDecoration(context, label: '账号'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: password,
            onChanged: (_) => onChanged(),
            obscureText: obscurePassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            decoration: _fieldDecoration(
              context,
              label: '密码',
              suffixIcon: IconButton(
                key: const ValueKey('login-password-visibility-toggle'),
                tooltip: obscurePassword ? '显示密码' : '隐藏密码',
                icon: Icon(
                  obscurePassword
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
                  size: 20,
                  color: journal.muted,
                ),
                onPressed: onTogglePassword,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

InputDecoration _fieldDecoration(
  BuildContext context, {
  required String label,
  Widget? suffixIcon,
}) {
  final journal = Journal.of(context);
  return InputDecoration(
    labelText: label,
    hintText: label,
    hintStyle: journal.metadata,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: journal.parchment,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: JournalRadius.mdBorder,
      borderSide: BorderSide(color: journal.controlBorderOnWell, width: 1.0),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: JournalRadius.mdBorder,
      borderSide: BorderSide(color: journal.controlBorderOnWell, width: 1.0),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: JournalRadius.mdBorder,
      borderSide: BorderSide(color: journal.accent, width: 1.4),
    ),
  );
}
