import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;

/// Recognized backend execution environments for Tillpost.
enum TillpostEnvironment {
  /// Live production environment (real transactions, real stock).
  production,

  /// Isolated test sandbox environment (port 8082, synthetic test database).
  test,

  /// Explicit custom server URL provided by administrator.
  custom,

  /// Production mode requested but no production URL has been configured.
  unconfigured,
}

/// Explicit configuration resolver and source auditor for Tillpost backend environments.
class TillpostEnvironmentConfig {
  final TillpostEnvironment environment;
  final String baseUrl;
  final String sourceReason;
  final bool isConfigured;
  final String? verifiedEnvironment;
  final String? serverInstanceId;
  final String? siteName;
  final bool isVerified;

  const TillpostEnvironmentConfig({
    required this.environment,
    required this.baseUrl,
    required this.sourceReason,
    this.isConfigured = true,
    this.verifiedEnvironment,
    this.serverInstanceId,
    this.siteName,
    this.isVerified = false,
  });

  /// Standard isolated test sandbox URL.
  static const String defaultTestUrl = 'http://127.0.0.1:8082';

  /// Shop server on the same machine; release builds fall back here when no URL is configured.
  static const String defaultShopUrl = 'http://127.0.0.1:8000';

  /// Return a new config updated with server-verified identity.
  TillpostEnvironmentConfig withVerification({
    required String serverEnv,
    String? serverInstanceId,
    String? siteName,
  }) {
    return TillpostEnvironmentConfig(
      environment: environment,
      baseUrl: baseUrl,
      sourceReason: sourceReason,
      isConfigured: isConfigured,
      verifiedEnvironment: serverEnv,
      serverInstanceId: serverInstanceId,
      siteName: siteName,
      isVerified: true,
    );
  }

  /// Create a configuration directly for an interactively selected target environment.
  static TillpostEnvironmentConfig forEnvironment(
    TillpostEnvironment env, {
    String? explicitUrl,
    Map<String, String>? environmentVariables,
  }) {
    final explicit = explicitUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return TillpostEnvironmentConfig(
        environment: env,
        baseUrl: _normalizeUrl(explicit),
        sourceReason: 'Explicit switch to ${env.name} with URL $explicit',
        isConfigured: true,
      );
    }

    final envVars = environmentVariables ?? (!kIsWeb ? Platform.environment : const {});
    switch (env) {
      case TillpostEnvironment.test:
        return const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.test,
          baseUrl: defaultTestUrl,
          sourceReason: 'Interactive selection: TEST SANDBOX (Port 8082)',
          isConfigured: true,
        );

      case TillpostEnvironment.production:
        final prodUrl = envVars['TILLPOST_PROD_URL']?.trim() ?? envVars['TILLPOST_SERVER_URL']?.trim();
        if (prodUrl != null && prodUrl.isNotEmpty) {
          return TillpostEnvironmentConfig(
            environment: TillpostEnvironment.production,
            baseUrl: _normalizeUrl(prodUrl),
            sourceReason: 'Interactive selection: PRODUCTION ($prodUrl)',
            isConfigured: true,
          );
        }
        return const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.unconfigured,
          baseUrl: '',
          sourceReason: 'Production selected but no TILLPOST_PROD_URL configured',
          isConfigured: false,
        );

      case TillpostEnvironment.custom:
        return TillpostEnvironmentConfig(
          environment: TillpostEnvironment.custom,
          baseUrl: explicitUrl ?? '',
          sourceReason: 'Custom server URL configuration',
          isConfigured: explicitUrl != null && explicitUrl.isNotEmpty,
        );

      case TillpostEnvironment.unconfigured:
        return const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.unconfigured,
          baseUrl: '',
          sourceReason: 'Unconfigured environment',
          isConfigured: false,
        );
    }
  }

  /// Human-readable display label for UI badges.
  String get displayName {
    switch (environment) {
      case TillpostEnvironment.test:
        return 'TEST SANDBOX';
      case TillpostEnvironment.production:
        return 'PRODUCTION';
      case TillpostEnvironment.custom:
        return 'CUSTOM SERVER';
      case TillpostEnvironment.unconfigured:
        return 'PRODUCTION (UNCONFIGURED)';
    }
  }

  /// Resolves the runtime backend environment using strict, documented precedence rules:
  ///
  /// 1. Explicit Constructor / Parameter: If [explicitBaseUrl] is passed and non-empty.
  /// 2. TILLPOST_SERVER_URL: Highest-priority environment override.
  /// 3. Conflicting Flag Resolution (Safety-First Precedence): If both test and production
  ///    flags are asserted, TEST mode takes precedence to protect live production data.
  /// 4. Explicit Test Selection: TILLPOST_TEST_MODE in {'1', 'true'} or TILLPOST_ENV == 'test'
  ///    targets the isolated test sandbox on port 8082.
  /// 5. Explicit Production Selection: TILLPOST_PROD_MODE in {'1', 'true'} or TILLPOST_ENV in {'production', 'prod'}.
  ///    Requires an explicitly configured production URL via TILLPOST_PROD_URL (or TILLPOST_SERVER_URL).
  ///    Does NOT hardcode localhost port 8000.
  /// 6. Default Fallback:
  ///    - Debug mode ([kDebugMode]): Safely defaults to isolated test sandbox (port 8082),
  ///      so developer runs never touch live shop data.
  ///    - Release mode (![kDebugMode]): TILLPOST_PROD_URL, else the local shop server
  ///      [defaultShopUrl]. Identity is still verified by the server handshake before setup.
  static TillpostEnvironmentConfig resolve({
    String? explicitBaseUrl,
    Map<String, String>? environmentVariables,
    bool isDebug = kDebugMode,
    bool isWeb = kIsWeb,
  }) {
    final explicit = explicitBaseUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      final isKnownTest = explicit.contains(':8082');
      final isKnownProd = explicit.contains(':8000');
      final TillpostEnvironment env;
      if (isKnownTest) {
        env = TillpostEnvironment.test;
      } else if (isKnownProd) {
        env = TillpostEnvironment.production;
      } else {
        env = TillpostEnvironment.custom;
      }
      return TillpostEnvironmentConfig(
        environment: env,
        baseUrl: _normalizeUrl(explicit),
        sourceReason: 'Explicit constructor baseUrl parameter',
      );
    }

    final env = environmentVariables ?? (!isWeb ? Platform.environment : const {});

    final serverUrl = env['TILLPOST_SERVER_URL']?.trim();
    final envMode = env['TILLPOST_ENV']?.trim().toLowerCase();
    final prodMode = env['TILLPOST_PROD_MODE']?.trim().toLowerCase();
    final testMode = env['TILLPOST_TEST_MODE']?.trim().toLowerCase();
    final prodUrl = env['TILLPOST_PROD_URL']?.trim();

    // 1. TILLPOST_SERVER_URL is the highest-priority override
    if (serverUrl != null && serverUrl.isNotEmpty) {
      final normServerUrl = _normalizeUrl(serverUrl);
      final isExplicitProd = normServerUrl.contains(':8000') || envMode == 'production' || envMode == 'prod' || prodMode == '1' || prodMode == 'true';
      final isExplicitTest = normServerUrl.contains(':8082') || (!isExplicitProd && (envMode == 'test' || testMode == '1' || testMode == 'true'));

      final TillpostEnvironment targetEnv;
      if (isExplicitProd) {
        targetEnv = TillpostEnvironment.production;
      } else if (isExplicitTest) {
        targetEnv = TillpostEnvironment.test;
      } else {
        targetEnv = TillpostEnvironment.custom;
      }

      return TillpostEnvironmentConfig(
        environment: targetEnv,
        baseUrl: normServerUrl,
        sourceReason: 'TILLPOST_SERVER_URL override',
      );
    }

    final isTestFlag = (testMode == '1' || testMode == 'true' || envMode == 'test');
    final isProdFlag = (prodMode == '1' || prodMode == 'true' || envMode == 'production' || envMode == 'prod');

    // 2. Conflicting Flags: Safety-First Precedence (Test wins over Prod)
    if (isTestFlag && isProdFlag) {
      return const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.test,
        baseUrl: defaultTestUrl,
        sourceReason: 'Conflicting flags detected: Safety-first precedence selected TEST SANDBOX',
      );
    }

    // 3. Explicit Test Selection
    if (isTestFlag) {
      final reason = (testMode == '1' || testMode == 'true')
          ? 'TILLPOST_TEST_MODE=$testMode'
          : 'TILLPOST_ENV=$envMode';
      return TillpostEnvironmentConfig(
        environment: TillpostEnvironment.test,
        baseUrl: defaultTestUrl,
        sourceReason: reason,
      );
    }

    // 4. Explicit Production Selection
    if (isProdFlag) {
      if (prodUrl != null && prodUrl.isNotEmpty) {
        final reason = (prodMode == '1' || prodMode == 'true')
            ? 'TILLPOST_PROD_MODE with TILLPOST_PROD_URL'
            : 'TILLPOST_ENV=$envMode with TILLPOST_PROD_URL';
        return TillpostEnvironmentConfig(
          environment: TillpostEnvironment.production,
          baseUrl: _normalizeUrl(prodUrl),
          sourceReason: reason,
        );
      }
      return const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        isConfigured: false,
        sourceReason: 'Production requested but no TILLPOST_PROD_URL or TILLPOST_SERVER_URL configured',
      );
    }

    // 5. Default Fallback
    if (isDebug) {
      return const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.test,
        baseUrl: defaultTestUrl,
        sourceReason: 'Debug build default (isolated test sandbox)',
      );
    }

    if (prodUrl != null && prodUrl.isNotEmpty) {
      return TillpostEnvironmentConfig(
        environment: TillpostEnvironment.production,
        baseUrl: _normalizeUrl(prodUrl),
        sourceReason: 'Release build with configured TILLPOST_PROD_URL',
      );
    }

    // Shop counter default: the always-on shop server on this machine.
    return const TillpostEnvironmentConfig(
      environment: TillpostEnvironment.production,
      baseUrl: defaultShopUrl,
      sourceReason: 'Release build default (local shop server)',
    );
  }

  static String _normalizeUrl(String url) {
    var trimmed = url.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// Safe diagnostic logging strictly without printing any credentials, tokens, or hashes.
  void logDiagnostic() {
    final status = isConfigured ? baseUrl : 'NOT CONFIGURED';
    debugPrint('[Tillpost Hub] Active Backend Environment: $displayName ($status) [Precedence Source: $sourceReason]');
  }
}
