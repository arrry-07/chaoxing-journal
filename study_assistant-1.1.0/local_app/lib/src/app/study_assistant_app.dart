import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';

import '../domain/scope/journal_scope.dart';
import '../features/widgets/update_dialog.dart';
import '../features/widgets/update_scope.dart';
import '../services/local_notification_service.dart';
import 'app_back_navigation_policy.dart';
import 'app_deep_links.dart';
import 'app_shell.dart';
import 'journal_motion.dart';
import 'transient_feedback.dart';
import 'unsaved_edit_guard.dart';

/// Shared state and callbacks injected by [StudyAssistantAppShell] into the
/// router factory so navigation stays cleanly decoupled from the app shell.
class StudyAssistantRouterBindings {
  const StudyAssistantRouterBindings({
    required this.navigatorKey,
    required this.rootNavObserver,
    required this.shellNavObserver,
    required this.scope,
    this.scopeGetter,
    this.authRefreshListenable,
    required this.campusController,
    required this.leaveGuard,
    required this.overlayResetSignal,
    required this.clock,
    required this.onExitApp,
    required this.fontChoice,
    required this.notificationTarget,
    this.permissionSettingsService,
    this.backupService,
    this.updateService,
    this.externalLinkService,
    this.feedbackSubmissionService,
    this.feedbackDiagnosticsLoader,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final AppNavigationObserver rootNavObserver;
  final AppNavigationObserver shellNavObserver;
  final JournalScopeData scope;
  final JournalScopeData Function()? scopeGetter;
  final Listenable? authRefreshListenable;
  final CampusController? campusController;

  JournalScopeData get currentScope =>
      scopeGetter != null ? scopeGetter!() : scope;
  final UnsavedEditGuard leaveGuard;
  final OverlayResetNotifier overlayResetSignal;
  final DateTime Function()? clock;
  final Future<void> Function()? onExitApp;
  final FontChoice Function() fontChoice;
  final String Function(String payload) notificationTarget;
  final PermissionSettingsService? permissionSettingsService;
  final BackupService? backupService;
  final AppUpdateService? updateService;
  final ExternalLinkService? externalLinkService;
  final FeedbackSubmissionService? feedbackSubmissionService;
  final Future<AppLogBundle> Function()? feedbackDiagnosticsLoader;
}

class StudyAssistantAppShell extends StatefulWidget {
  const StudyAssistantAppShell({
    super.key,
    required this.scope,
    required this.notificationService,
    required this.routerBuilder,
    required this.isCampusRoute,
    this.updateController,
    this.clock,
    this.onExitApp,
    this.campusController,
    this.permissionSettingsService,
    this.backupService,
    this.updateService,
    this.externalLinkService,
    this.feedbackSubmissionService,
    this.feedbackDiagnosticsLoader,
  });

  final JournalScopeData scope;
  final LocalNotificationService notificationService;
  final GoRouter Function(StudyAssistantRouterBindings bindings) routerBuilder;
  final bool Function(String path) isCampusRoute;
  final CampusController? campusController;
  final AppUpdateController? updateController;
  final DateTime Function()? clock;
  final Future<void> Function()? onExitApp;
  final PermissionSettingsService? permissionSettingsService;
  final BackupService? backupService;
  final AppUpdateService? updateService;
  final ExternalLinkService? externalLinkService;
  final FeedbackSubmissionService? feedbackSubmissionService;
  final Future<AppLogBundle> Function()? feedbackDiagnosticsLoader;

  @override
  State<StudyAssistantAppShell> createState() => _StudyAssistantAppShellState();
}

class _StudyAssistantAppShellState extends State<StudyAssistantAppShell>
    with WidgetsBindingObserver {
  JournalScopeData get scope => widget.scope;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _leaveGuard = UnsavedEditGuard();
  final _notificationFeedback = TransientFeedbackController();
  final _overlayResetSignal = OverlayResetNotifier();
  late final AppNavigationObserver _rootNavObserver = AppNavigationObserver(
    _overlayResetSignal.markChanged,
  );
  late final AppNavigationObserver _shellNavObserver = AppNavigationObserver(
    _overlayResetSignal.markChanged,
  );
  late final GoRouter _router;
  late final _RouterAuthRelay _routerAuthRelay;
  late final AppUpdateController _updates;
  late Listenable _boundScopeListenable;
  bool _pendingUpdatePrompt = false;
  bool _notificationRouterReady = false;
  bool? _campusNoticeDetails;
  bool? _campusNoticeUrgency;
  List<int>? _campusNoticeOffsets;
  int? _campusPrivacyCleanupRevision;

  void _bindScopeListenable(JournalScopeData s) {
    _boundScopeListenable = Listenable.merge([
      s.display.displayListenable,
      s.session.contextListenable,
      s.reminders.settingsListenable,
    ])..addListener(_handleScopeChanged);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates =
        widget.updateController ??
        AppUpdateController(ignoredVersionStore: scope.display);
    _lastAuthenticated = scope.session.isAuthenticated;
    _lastAccountEpoch = scope.session.accountEpoch;
    _lastAccountHash = scope.session.accountHash;
    _themeMode = scope.display.display.themeMode;
    _fontChoice = scope.display.display.fontChoice;
    _routerAuthRelay = _RouterAuthRelay(scope.session.authListenable);
    _router = widget.routerBuilder(
      StudyAssistantRouterBindings(
        navigatorKey: _navigatorKey,
        rootNavObserver: _rootNavObserver,
        shellNavObserver: _shellNavObserver,
        scope: scope,
        scopeGetter: () => scope,
        authRefreshListenable: _routerAuthRelay,
        campusController: widget.campusController,
        leaveGuard: _leaveGuard,
        overlayResetSignal: _overlayResetSignal,
        clock: widget.clock,
        onExitApp: widget.onExitApp,
        fontChoice: () => _fontChoice,
        notificationTarget: _notificationTarget,
        permissionSettingsService: widget.permissionSettingsService,
        backupService: widget.backupService,
        updateService: widget.updateService,
        externalLinkService: widget.externalLinkService,
        feedbackSubmissionService: widget.feedbackSubmissionService,
        feedbackDiagnosticsLoader: widget.feedbackDiagnosticsLoader,
      ),
    );
    widget.notificationService.setPayloadHandler(_handleNotificationPayload);
    _bindScopeListenable(scope);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _notificationRouterReady = true;
      _updateCampusNoticePolicy();
      _checkUpdateOnStartup();
    });
  }

  @override
  void didUpdateWidget(covariant StudyAssistantAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scope, widget.scope)) {
      _boundScopeListenable.removeListener(_handleScopeChanged);
      _bindScopeListenable(widget.scope);
      _routerAuthRelay.rebind(widget.scope.session.authListenable);
      _handleScopeChanged(forceScopeReplacement: true);
    }
  }

  late JournalThemeMode _themeMode;
  late FontChoice _fontChoice;
  bool _lastAuthenticated = false;
  int _lastAccountEpoch = 0;
  String? _lastAccountHash;

  void _handleScopeChanged({bool forceScopeReplacement = false}) {
    final display = scope.display.display;
    final mode = display.themeMode;
    if (_themeMode != mode) setState(() => _themeMode = mode);
    final fontChoice = display.fontChoice;
    if (_fontChoice != fontChoice) setState(() => _fontChoice = fontChoice);
    _handleSessionIdentityChanged(forceScopeReplacement: forceScopeReplacement);
    _updateCampusNoticePolicy();
  }

  void _updateCampusNoticePolicy() {
    final campus = widget.campusController;
    if (campus == null) return;
    final details = widget.notificationService.showDetails;
    final urgency = widget.notificationService.allowUrgentNightBreakthrough;
    final offsets = scope.session.isAuthenticated
        ? scope.reminders.reminderOffsetsMinutes
        : null;
    final privacyRevision = scope.reminders.campusPrivacyCleanupRevision;
    if (details == _campusNoticeDetails &&
        urgency == _campusNoticeUrgency &&
        listEquals(offsets, _campusNoticeOffsets) &&
        privacyRevision == _campusPrivacyCleanupRevision) {
      return;
    }
    _campusNoticeDetails = details;
    _campusNoticeUrgency = urgency;
    _campusNoticeOffsets = offsets;
    _campusPrivacyCleanupRevision = privacyRevision;
    unawaited(campus.replan(clearVisible: !details));
  }

  /// Account replacement must invalidate the old dialog/approval before a new
  /// page can inherit it. Other domain notifications leave the guard alone.
  void _handleSessionIdentityChanged({bool forceScopeReplacement = false}) {
    final authenticated = scope.session.isAuthenticated;
    final epoch = scope.session.accountEpoch;
    final accountHash = scope.session.accountHash;
    if (!forceScopeReplacement &&
        authenticated == _lastAuthenticated &&
        epoch == _lastAccountEpoch &&
        accountHash == _lastAccountHash) {
      return;
    }
    final wasAuthenticated = _lastAuthenticated;
    _lastAuthenticated = authenticated;
    _lastAccountEpoch = epoch;
    _lastAccountHash = accountHash;
    _leaveGuard.invalidate();
    _notificationFeedback.dismiss();
    // Account-bound secondary/editor pages (including /plan with a cached
    // accountEpoch and query-scoped views) must be evicted on an in-place
    // account replacement so stale state cannot leak or block saves.
    if (authenticated && wasAuthenticated) {
      final uri = AppShell.currentUriOf(_router);
      final isCleanRootTab =
          AppShell.primaryTabPaths.contains(uri.path) && !uri.hasQuery;
      final isStaticRoute =
          uri.path == '/login' ||
          widget.isCampusRoute(uri.path) ||
          uri.path == '/help' ||
          uri.path == '/open-source';
      if (!isCleanRootTab && !isStaticRoute) {
        _router.go('/assignments');
      }
    }
  }

  Future<void> _checkUpdateOnStartup() async {
    _pendingUpdatePrompt = await _updates.checkOnStartup();
    _showPendingUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _showPendingUpdate();
  }

  void _showPendingUpdate() {
    if (!mounted || !_pendingUpdatePrompt) return;
    if (_updates.hasShownDialog) {
      _pendingUpdatePrompt = false;
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final c = _navigatorKey.currentContext;
    if (c != null && c.mounted && _updates.phase == UpdatePhase.available) {
      _pendingUpdatePrompt = false;
      showUpdateDialog(c, _updates, refreshOnOpen: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundScopeListenable.removeListener(_handleScopeChanged);
    _notificationFeedback.dispose();
    _overlayResetSignal.dispose();
    if (widget.updateController == null) _updates.dispose();
    _router.dispose();
    _routerAuthRelay.dispose();
    widget.notificationService.setPayloadHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UnsavedEditGuardScope(
      guard: _leaveGuard,
      child: AppUpdateScope(
        controller: _updates,
        child: JournalScope(
          data: scope,
          campus: widget.campusController,
          child: MaterialApp.router(
            title: '学习通课业手记',
            debugShowCheckedModeBanner: false,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: StudyAssistantTheme.forFont(_fontChoice, Brightness.light),
            darkTheme: StudyAssistantTheme.forFont(
              _fontChoice,
              Brightness.dark,
            ),
            themeAnimationDuration: JournalMotion.themeTransitionDuration(
              context,
            ),
            themeAnimationCurve: JournalMotion.easeOut,
            themeMode: switch (_themeMode) {
              JournalThemeMode.system => ThemeMode.system,
              JournalThemeMode.light => ThemeMode.light,
              JournalThemeMode.dark => ThemeMode.dark,
            },
            routerConfig: _router,
          ),
        ),
      ),
    );
  }

  void _handleNotificationPayload(String payload) {
    unawaited(_navigateForNotification(payload));
  }

  String _notificationTarget(String payload) {
    final campus = widget.campusController;
    if (campus != null && AppDeepLinks.isCampusPayload(payload)) {
      return AppDeepLinks.campusNotificationLocation(
        payload,
        contains: (value) =>
            campus.events.any((event) => event.deepLinkId == value),
      )!;
    }
    var missing = false;
    final target = AppDeepLinks.notificationLocation(
      payload,
      containsAssignment: (id) {
        final exists =
            (scope.home.findAssignment(id) ?? scope.sync.findAssignment(id)) !=
            null;
        missing = !exists;
        return exists;
      },
      containsManualEntry: (id) =>
          scope.notebook.notebook.entries.any((item) => item.id == id),
    );
    if (missing) {
      debugPrint(
        '[NotificationRoute] assignment_missing_from_current_snapshot',
      );
      final epoch = scope.session.accountEpoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || epoch != scope.session.accountEpoch) return;
        final context = _navigatorKey.currentContext;
        if (context != null) {
          _notificationFeedback.show(
            context,
            const SnackBar(content: Text('通知对应的课业暂不可用，已返回课业列表')),
          );
        }
      });
    }
    return target;
  }

  Future<void> _navigateForNotification(String payload) async {
    final epoch = scope.session.accountEpoch;
    final campus = AppDeepLinks.isCampusPayload(payload)
        ? widget.campusController
        : null;
    final campusEpoch = campus?.campusBindingEpoch;
    // Only a cached click delivered during initState needs the first frame.
    // Warm clicks must enter the shared guard immediately: delaying them a
    // frame would let older notifications supersede a newer tab selection.
    if (!_notificationRouterReady) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || scope.session.accountEpoch != epoch) return;
    final target = _notificationTarget(payload);
    // A notification for the exact current route (including query parameters)
    // must not ask to discard a draft or approve a future exit; a query-scoped
    // recovery view like /assignments?scope=noDeadline must still navigate home.
    if (AppShell.currentUriOf(_router).toString() == target) return;
    // A dirty editor must not be replaced by a notification deep link without
    // the same confirmation used for back navigation. `navigate` also makes
    // concurrent notifications/tabs resolve to one winning destination.
    await _leaveGuard.navigate(
      isCurrent: () =>
          mounted &&
          scope.session.accountEpoch == epoch &&
          campus?.campusBindingEpoch == campusEpoch,
      // A same-account sync can remove the record while the discard dialog
      // is open. Resolve again at commit, without delaying guard ordering.
      action: () => _router.go(_notificationTarget(payload)),
    );
  }
}

class _RouterAuthRelay extends ChangeNotifier {
  _RouterAuthRelay(this._source) {
    _source.addListener(_forward);
  }

  Listenable _source;
  bool _disposed = false;

  void _forward() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void rebind(Listenable next) {
    if (_disposed) return;
    if (!identical(_source, next)) {
      _source.removeListener(_forward);
      _source = next;
      _source.addListener(_forward);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _source.removeListener(_forward);
    super.dispose();
  }
}
