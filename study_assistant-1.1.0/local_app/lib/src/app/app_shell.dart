import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';

import '../domain/scope/journal_scope.dart';
import '../features/widgets/journal_floating_nav_bar.dart';
import '../features/widgets/update_scope.dart';
import 'app_back_navigation_policy.dart';
import 'clawd_companion_controller.dart';
import 'journal.dart';
import 'journal_motion.dart';
import 'transient_feedback.dart';
import 'unsaved_edit_guard.dart';

export 'study_assistant_theme.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.scope,
    required this.child,
    this.leaveGuard,
    this.clock,
    this.onExitApp,
    this.overlayResetListenable,
    this.onClawdBubbleTap,
  });

  final JournalScopeData? scope;
  final Widget child;
  final UnsavedEditGuard? leaveGuard;
  final DateTime Function()? clock;
  final Future<void> Function()? onExitApp;
  final Listenable? overlayResetListenable;
  final ValueChanged<ClawdPageContextSnapshot>? onClawdBubbleTap;

  static const Set<String> primaryTabPaths = {
    '/assignments',
    '/calendar',
    '/stats',
    '/profile',
  };

  /// Resolves the true top-most route URI (preserving query parameters),
  /// including imperative `push()` routes that `routeInformationProvider.value.uri`
  /// overwrites when `GoRouter.optionURLReflectsImperativeAPIs` is false.
  static Uri currentUriOf(GoRouter router) {
    final configuration = router.routerDelegate.currentConfiguration;
    final lastMatch = configuration.lastOrNull;
    if (lastMatch is ImperativeRouteMatch) {
      if (lastMatch.matches.uri.path.isNotEmpty) {
        return lastMatch.matches.uri;
      }
      if (lastMatch.matchedLocation.isNotEmpty) {
        return Uri.parse(lastMatch.matchedLocation);
      }
    }
    if (configuration.uri.path.isNotEmpty) {
      return configuration.uri;
    }
    if (lastMatch != null && lastMatch.matchedLocation.isNotEmpty) {
      return Uri.parse(lastMatch.matchedLocation);
    }
    return router.routeInformationProvider.value.uri;
  }

  /// Resolves the true top-most route path (without query parameters).
  static String currentLocationOf(GoRouter router) => currentUriOf(router).path;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final ClawdCompanionController _clawdController;
  late JournalScopeData _boundScope;
  late Listenable _boundListenable;
  Timer? _returnTimer;
  UnsavedEditGuard? _leaveGuard;
  GoRouter? _boundRouter;
  Listenable? _routerListenable;
  late AppBackNavigationPolicy _backPolicy;
  final _exitFeedback = TransientFeedbackController();
  Timer? _exitArmTimer;
  bool _exitArmed = false;
  bool _handlingRootBack = false;
  String? _lastKnownUri;
  late int _lastAccountEpoch;
  String? _lastAccountHash;
  DateTime? _lastClawdDiscoveryAt;
  bool? _lastRouteIsCurrent;
  bool _appResumed = true;
  bool _tickerEnabled = true;
  bool _reducedMotion = false;

  void _bindScope(JournalScopeData nextScope) {
    _boundScope = nextScope;
    _boundListenable = Listenable.merge([
      nextScope.session.contextListenable,
      nextScope.sync.listenable,
      nextScope.display.displayListenable,
    ])..addListener(_handleScopeChange);
  }

  void _rebindScopeIfNeeded(JournalScopeData nextScope) {
    if (identical(_boundScope, nextScope)) return;
    _boundScope.cloudSync.setCloudForegroundActive(false);
    _boundListenable.removeListener(_handleScopeChange);
    _bindScope(nextScope);
    _boundScope.cloudSync.setCloudForegroundActive(_appResumed);
    _lastAccountEpoch = _boundScope.session.accountEpoch;
    _lastAccountHash = _boundScope.session.accountHash;
    _lastClawdDiscoveryAt =
        _boundScope.sync.lastQuickRefreshDiscovery?.observedAt;
    _clawdController.resetForAccountChange();
    _syncClawdEnvironment();
    _resetExitWindow();
  }

  @override
  void initState() {
    super.initState();
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _clawdController = ClawdCompanionController(
      clock: widget.clock,
      onBubbleTapExtension: widget.onClawdBubbleTap,
      onAction: _handleClawdAction,
    );
    _backPolicy = AppBackNavigationPolicy(clock: widget.clock);
    _bindScope(widget.scope ?? JournalScope.readOf(context));
    _lastAccountEpoch = _boundScope.session.accountEpoch;
    _lastAccountHash = _boundScope.session.accountHash;
    _lastClawdDiscoveryAt =
        _boundScope.sync.lastQuickRefreshDiscovery?.observedAt;
    widget.overlayResetListenable?.addListener(_handleOverlayReset);
    WidgetsBinding.instance.addObserver(this);
    _syncClawdEnvironment(notify: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _boundScope.cloudSync.setCloudForegroundActive(_appResumed);
      unawaited(_boundScope.sync.runDueAutoSync());
    });
  }

  void _syncClawdEnvironment({bool notify = true}) {
    final sync = _boundScope.sync;
    final isSyncing =
        sync.isLoading || sync.syncReport.phase == SyncPhase.running;
    final hasError = ClawdCompanionController.resolveHasBlockingSyncNotice(
      sync,
    );
    _clawdController.updateEnvironment(
      displayPrefs: _boundScope.display.display,
      appResumed: _appResumed,
      tickerEnabled: _tickerEnabled,
      reducedMotion: _reducedMotion,
      isSyncing: isSyncing,
      hasSyncErrorOrPending: hasError,
      notify: notify,
    );
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      _backPolicy = AppBackNavigationPolicy(clock: widget.clock);
    }
    if (oldWidget.onClawdBubbleTap != widget.onClawdBubbleTap) {
      _clawdController.onBubbleTapExtension = widget.onClawdBubbleTap;
    }
    _rebindScopeIfNeeded(widget.scope ?? JournalScope.readOf(context));
    if (oldWidget.overlayResetListenable != widget.overlayResetListenable) {
      oldWidget.overlayResetListenable?.removeListener(_handleOverlayReset);
      widget.overlayResetListenable?.addListener(_handleOverlayReset);
      _resetExitWindow();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebindScopeIfNeeded(widget.scope ?? JournalScope.of(context));
    _leaveGuard = widget.leaveGuard ?? UnsavedEditGuardScope.maybeOf(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reducedMotion = JournalMotion.isReducedMotion(context);
    _syncClawdEnvironment(notify: false);
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (_lastRouteIsCurrent != null && _lastRouteIsCurrent != isCurrent) {
      _resetExitWindow();
    }
    _lastRouteIsCurrent = isCurrent;
  }

  @override
  void dispose() {
    _returnTimer?.cancel();
    _boundScope.cloudSync.setCloudForegroundActive(false);
    _exitArmTimer?.cancel();
    _boundListenable.removeListener(_handleScopeChange);
    widget.overlayResetListenable?.removeListener(_handleOverlayReset);
    _routerListenable?.removeListener(_handleRouteChange);
    _exitFeedback.dispose();
    _clawdController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _resetExitWindow() {
    _exitArmTimer?.cancel();
    _exitArmTimer = null;
    _backPolicy.resetExitWindow();
    _exitFeedback.dismiss();
    if (_exitArmed && mounted) {
      setState(() => _exitArmed = false);
    } else {
      _exitArmed = false;
    }
  }

  void _handleOverlayReset() {
    _exitArmTimer?.cancel();
    _exitArmTimer = null;
    _backPolicy.resetExitWindow();
    if (mounted) {
      _exitFeedback.dismiss();
      if (_exitArmed) {
        setState(() => _exitArmed = false);
      }
    } else {
      _exitArmed = false;
    }
  }

  void _armExitWindow() {
    _exitArmTimer?.cancel();
    if (!_exitArmed && mounted) {
      setState(() => _exitArmed = true);
    } else {
      _exitArmed = true;
    }
    _exitArmTimer = Timer(_backPolicy.exitWindow, () {
      _exitArmTimer = null;
      _backPolicy.resetExitWindow();
      if (_exitArmed && mounted) {
        setState(() => _exitArmed = false);
      } else {
        _exitArmed = false;
      }
    });
  }

  void _handleClawdAction(ClawdBubbleAction action) {
    final scope = _boundScope;
    final router = _boundRouter;
    if (!mounted ||
        router == null ||
        scope.session.accountEpoch != _lastAccountEpoch ||
        scope.session.accountHash != _lastAccountHash ||
        !_clawdController.onPrimaryTab) {
      return;
    }
    switch (action.kind) {
      case ClawdBubbleActionKind.openAssignment:
        final id = action.assignmentId;
        if (id != null &&
            scope.session.isAuthenticated &&
            (scope.home.findAssignment(id) ?? scope.sync.findAssignment(id)) !=
                null) {
          unawaited(router.push('/assignments/${Uri.encodeComponent(id)}'));
        }
      case ClawdBubbleActionKind.openDailyPlan:
        if (scope.session.isAuthenticated) unawaited(router.push('/plan'));
      case ClawdBubbleActionKind.quickRefresh:
        if (scope.session.isAuthenticated &&
            !scope.sync.isLoading &&
            scope.sync.syncReport.phase != SyncPhase.running) {
          unawaited(scope.sync.syncAssignments());
        }
      case ClawdBubbleActionKind.quiet:
        break;
    }
  }

  void _handleScopeChange() {
    final scope = _boundScope;
    final epoch = scope.session.accountEpoch;
    final hash = scope.session.accountHash;
    if (epoch != _lastAccountEpoch || hash != _lastAccountHash) {
      _lastAccountEpoch = epoch;
      _lastAccountHash = hash;
      _lastClawdDiscoveryAt = null;
      _clawdController.resetForAccountChange();
      _resetExitWindow();
    }
    _syncClawdEnvironment();
    final confirmation = scope.sync.consumeReturnCheckConfirmation();
    if (confirmation != null &&
        confirmation.accountEpoch == scope.session.accountEpoch) {
      InteractionFeedback.trigger(
        scope.display.display,
        kind: InteractionSoundKind.complete,
      );
      _clawdController.reportBusinessEvent(
        ClawdBusinessEvent.submissionConfirmed,
        assignmentId: confirmation.assignmentId,
      );
    }

    final discovery = scope.sync.lastQuickRefreshDiscovery;
    if (!scope.sync.isLoading &&
        discovery != null &&
        discovery.accountEpoch == epoch &&
        discovery.observedAt != _lastClawdDiscoveryAt) {
      _lastClawdDiscoveryAt = discovery.observedAt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !identical(_boundScope, scope) ||
            scope.session.accountEpoch != epoch) {
          return;
        }
        _clawdController.reportBusinessEvent(
          discovery.assignmentId == null
              ? ClawdBusinessEvent.newNotice
              : ClawdBusinessEvent.newWork,
          assignmentId: discovery.assignmentId,
        );
      });
    }
  }

  void _handleRouteChange() {
    final router = _boundRouter;
    if (router == null) return;
    final nextUri = AppShell.currentUriOf(router).toString();
    if (nextUri == _lastKnownUri) return;
    _lastKnownUri = nextUri;
    _applyClawdRouteState(AppShell.currentLocationOf(router));
    _resetExitWindow();
  }

  void _applyClawdRouteState(String path) {
    final tab = switch (path) {
      '/assignments' => ClawdPrimaryTab.home,
      '/calendar' => ClawdPrimaryTab.calendar,
      '/stats' => ClawdPrimaryTab.stats,
      '/profile' => ClawdPrimaryTab.profile,
      _ => null,
    };
    if (tab != null) {
      _clawdController.handleTabChanged(tab);
    } else {
      _clawdController.handleSecondaryRouteEntered();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextResumed = state == AppLifecycleState.resumed;
    _boundScope.cloudSync.setCloudForegroundActive(nextResumed);
    if (_appResumed != nextResumed) {
      _appResumed = nextResumed;
      _syncClawdEnvironment();
    }
    if (state == AppLifecycleState.resumed) {
      _resetExitWindow();
      _returnTimer?.cancel();
      _returnTimer = Timer(const Duration(milliseconds: 600), () async {
        await _boundScope.sync.checkReturnedAssignment();
        if (mounted) unawaited(_boundScope.sync.runDueAutoSync());
      });
    } else {
      _returnTimer?.cancel();
      _boundScope.sync.markAssignmentVisitLeftApp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.of(context);
    if (!identical(_boundRouter, router)) {
      _routerListenable?.removeListener(_handleRouteChange);
      _boundRouter = router;
      _routerListenable = Listenable.merge([
        router.routerDelegate,
        router.routeInformationProvider,
      ]);
      _lastKnownUri = AppShell.currentUriOf(router).toString();
      _routerListenable!.addListener(_handleRouteChange);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_boundRouter, router)) return;
        _applyClawdRouteState(AppShell.currentLocationOf(router));
      });
    }
    return ListenableBuilder(
      listenable: _routerListenable!,
      builder: (context, _) {
        final resolved = AppShell.currentLocationOf(router);
        final location = resolved.isNotEmpty
            ? resolved
            : GoRouterState.of(context).matchedLocation;
        final currentUri = AppShell.currentUriOf(router);
        final showTabBar = AppShell.primaryTabPaths.contains(location);
        final useRail = showTabBar && JournalLayout.useNavigationRail(context);
        final showBottomNav = showTabBar && !useRail;
        final canPopRoute = router.canPop();
        final exitArmedOnCleanHome =
            _exitArmed &&
            !canPopRoute &&
            AppBackNavigationPolicy.isCleanHome(currentUri) &&
            _backPolicy.isExitArmed();
        // Hand predictive-back desktop preview back to Android 14+ when clean
        // home is already armed within the 2s exit window (UI-039). Keep
        // custom onExitApp test overrides routed through onPopInvokedWithResult.
        final allowPredictiveExit =
            exitArmedOnCleanHome && widget.onExitApp == null;
        final updates = AppUpdateScope.maybeOf(context);
        final journal = Journal.of(context);
        final selectedIndex = _indexFor(location);
        final activeRailFg = journal.isDark ? journal.accent : journal.ink;
        final railIndicatorColor = journal.isDark
            ? journal.accent.withValues(alpha: 0.20)
            : journal.sage;

        final Widget bodyContent = useRail
            ? SafeArea(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NavigationRail(
                      key: const ValueKey('journal-nav-rail'),
                      backgroundColor: journal.sheetElevated,
                      indicatorColor: railIndicatorColor,
                      indicatorShape: const StadiumBorder(),
                      minWidth: 76,
                      scrollable: true,
                      labelType: NavigationRailLabelType.all,
                      selectedIndex: selectedIndex,
                      onDestinationSelected: (index) =>
                          unawaited(_selectDestination(index)),
                      selectedLabelTextStyle: journal.micro.copyWith(
                        color: activeRailFg,
                        fontWeight: FontWeight.w600,
                      ),
                      unselectedLabelTextStyle: journal.micro.copyWith(
                        color: journal.muted,
                      ),
                      destinations: [
                        for (final tab in JournalNavTab.values)
                          NavigationRailDestination(
                            icon: JournalNavIcon(
                              tab: tab,
                              selected: false,
                              color: journal.muted,
                              accentColor: journal.accent,
                            ),
                            selectedIcon: JournalNavIcon(
                              tab: tab,
                              selected: true,
                              color: activeRailFg,
                              accentColor: journal.accent,
                            ),
                            label: Text(tab.label),
                          ),
                      ],
                    ),
                    VerticalDivider(
                      width: 0.8,
                      thickness: 0.8,
                      color: journal.divider,
                    ),
                    Expanded(child: widget.child),
                  ],
                ),
              )
            : SafeArea(bottom: !showBottomNav, child: widget.child);

        return ClawdCompanionScope(
          controller: _clawdController,
          child: PopScope(
            canPop: canPopRoute || allowPredictiveExit,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) {
                if (allowPredictiveExit) _resetExitWindow();
                return;
              }
              unawaited(_handleRootBack(router));
            },
            child: Scaffold(
              extendBody: showBottomNav,
              body: bodyContent,
              bottomNavigationBar: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ValueListenableBuilder<SyncStatusSnapshot>(
                      valueListenable: _boundScope.sync.listenable,
                      builder: (context, syncSnap, _) {
                        final message = syncSnap.returnCheckMessage;
                        if (message == null) return const SizedBox.shrink();
                        final epoch = syncSnap.accountEpoch;
                        return TimedReturnCheck(
                          key: ValueKey((epoch, message)),
                          message: message,
                          onDismiss: () {
                            if (_boundScope.sync.accountEpoch == epoch &&
                                _boundScope.sync.returnCheckMessage ==
                                    message) {
                              _boundScope.sync.dismissReturnCheck();
                            }
                          },
                        );
                      },
                    ),
                    if (updates != null)
                      UpdateDownloadBanner(controller: updates),
                    AnimatedSwitcher(
                      duration: JournalMotion.duration(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      // Leaving a primary tab removes the bar at once: an outgoing
                      // bar would keep reserving layout height for 200ms and then
                      // make the pushed page jump when it finally disappeared.
                      reverseDuration: Duration.zero,
                      switchInCurve: JournalMotion.easeOut,
                      switchOutCurve: JournalMotion.easeOut,
                      transitionBuilder: (child, animation) => SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.35),
                          end: Offset.zero,
                        ).animate(animation),
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: showBottomNav
                          ? JournalFloatingNavBar(
                              key: const ValueKey('journal-floating-nav'),
                              selectedIndex: selectedIndex,
                              onSelected: (index) =>
                                  unawaited(_selectDestination(index)),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('journal-floating-nav-hidden'),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleRootBack(GoRouter router) async {
    if (_handlingRootBack || !mounted) return;
    _handlingRootBack = true;
    final epoch = _boundScope.session.accountEpoch;
    try {
      final currentUri = AppShell.currentUriOf(router);
      final canPop = router.canPop();
      final action = _backPolicy.decide(
        currentUri: currentUri,
        canPopNavigator: canPop,
      );
      switch (action) {
        case AppBackAction.popNavigator:
          if (canPop) await router.routerDelegate.popRoute();
          return;
        case AppBackAction.goHome:
          await _navigateHomeOnBack(router, epoch);
          return;
        case AppBackAction.armHomeExit:
          _armExitWindow();
          _showExitArmFeedback();
          return;
        case AppBackAction.exitApp:
          _resetExitWindow();
          final exit = widget.onExitApp ?? SystemNavigator.pop;
          await exit();
          return;
      }
    } finally {
      _handlingRootBack = false;
    }
  }

  Future<void> _navigateHomeOnBack(GoRouter router, int epoch) async {
    void goHome() {
      if (!mounted || _boundScope.session.accountEpoch != epoch) return;
      _resetExitWindow();
      router.go('/assignments');
    }

    final guard = _leaveGuard;
    if (guard == null) {
      goHome();
      return;
    }
    await guard.navigate(
      isCurrent: () => mounted && _boundScope.session.accountEpoch == epoch,
      action: goHome,
    );
  }

  void _showExitArmFeedback() {
    if (!mounted) return;
    final journal = Journal.of(context);
    _exitFeedback.show(
      context,
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: journal.ink,
        content: Text(
          '再滑一次退出课业手记',
          style: journal.metadata.copyWith(color: journal.onInvertedSurface),
        ),
      ),
    );
  }

  Future<void> _selectDestination(int index) async {
    Future<void> go() async {
      final router = GoRouter.of(context);
      final from = AppShell.currentUriOf(router).toString();
      final to = switch (index) {
        0 => '/assignments',
        1 => '/calendar',
        2 => '/stats',
        3 => '/profile',
        _ => null,
      };
      if (to == null) return;
      if (to != from) {
        _resetExitWindow();
        JournalMotion.tap(_boundScope.display.display);
      }
      router.go(to);
    }

    final guard = _leaveGuard;
    if (guard == null) {
      await go();
      return;
    }
    await guard.navigate(isCurrent: () => mounted, action: go);
  }

  int _indexFor(String location) {
    if (location.startsWith('/calendar')) return 1;
    if (location.startsWith('/stats')) return 2;
    if (location.startsWith('/profile')) return 3;
    return 0;
  }
}
