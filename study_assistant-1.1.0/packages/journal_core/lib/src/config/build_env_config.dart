import 'package:meta/meta.dart';

/// Resolved update manifest URLs for [AppUpdateService.withGiteeDefaults].
@immutable
class UpdateManifestUrlResolution {
  const UpdateManifestUrlResolution({
    required this.manifestUrl,
    required this.stableManifestUrl,
    required this.manualManifestUrl,
    required this.officialDualSource,
  });

  final String manifestUrl;
  final String stableManifestUrl;
  final String manualManifestUrl;
  final bool officialDualSource;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdateManifestUrlResolution &&
          manifestUrl == other.manifestUrl &&
          stableManifestUrl == other.stableManifestUrl &&
          manualManifestUrl == other.manualManifestUrl &&
          officialDualSource == other.officialDualSource;

  @override
  int get hashCode => Object.hash(
    manifestUrl,
    stableManifestUrl,
    manualManifestUrl,
    officialDualSource,
  );
}

/// Single canonical source of truth for all compile-time `--dart-define`
/// build environment switches across the workspace.
abstract final class BuildEnvConfig {
  static const bool perfDiagnostics = bool.fromEnvironment('PERF_DIAGNOSTICS');

  static const bool authDiagnostics = bool.fromEnvironment('AUTH_DIAGNOSTICS');

  static const bool demoMode = bool.fromEnvironment('DEMO_MODE');

  static const String updateManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
  );

  static const String updateStableManifestUrl = String.fromEnvironment(
    'UPDATE_STABLE_MANIFEST_URL',
  );

  static const String updateManualManifestUrl = String.fromEnvironment(
    'UPDATE_MANUAL_MANIFEST_URL',
  );

  static const String cloudSyncSupabaseBaseUrl = String.fromEnvironment(
    'CLOUD_SYNC_SUPABASE_BASE_URL',
  );

  static const String cloudSyncSupabasePublishableKey = String.fromEnvironment(
    'CLOUD_SYNC_SUPABASE_PUBLISHABLE_KEY',
  );

  static const String feedbackSupabaseBaseUrl = String.fromEnvironment(
    'FEEDBACK_SUPABASE_BASE_URL',
    defaultValue: 'https://pooyjftjyjfjswyxfstz.supabase.co',
  );

  static const String feedbackSupabasePublishableKey = String.fromEnvironment(
    'FEEDBACK_SUPABASE_PUBLISHABLE_KEY',
  );

  /// Resolves update manifest channels while preserving the v2.4.0 coexistence
  /// priority contract: any non-empty legacy `UPDATE_MANIFEST_URL` (including a
  /// whitespace-only override) takes precedence over channel-specific URLs and
  /// disables official dual-source, while surrounding spaces on non-blank URLs
  /// are trimmed.
  static UpdateManifestUrlResolution resolveUpdateManifestUrls({
    String legacyUrl = updateManifestUrl,
    String stableUrl = updateStableManifestUrl,
    String manualUrl = updateManualManifestUrl,
    required String defaultStableUrl,
    required String defaultManualUrl,
  }) {
    String normalizePreservingBlankOverride(String raw) {
      final trimmed = raw.trim();
      return trimmed.isNotEmpty ? trimmed : raw;
    }

    if (legacyUrl.isNotEmpty) {
      return UpdateManifestUrlResolution(
        manifestUrl: normalizePreservingBlankOverride(legacyUrl),
        stableManifestUrl: '',
        manualManifestUrl: '',
        officialDualSource: false,
      );
    }
    final hasCustomManifest = stableUrl.isNotEmpty || manualUrl.isNotEmpty;
    return UpdateManifestUrlResolution(
      manifestUrl: '',
      stableManifestUrl: hasCustomManifest
          ? normalizePreservingBlankOverride(stableUrl)
          : defaultStableUrl,
      manualManifestUrl: hasCustomManifest
          ? normalizePreservingBlankOverride(manualUrl)
          : defaultManualUrl,
      officialDualSource: !hasCustomManifest,
    );
  }
}
