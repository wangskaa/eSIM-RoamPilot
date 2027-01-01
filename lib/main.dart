import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'l10n/app_localizations.dart';

import 'config.dart';
import 'theme/app_theme.dart';
import 'settings/app_settings.dart';
import 'package:logging/logging.dart';
import 'package:flutter/foundation.dart';
import 'services/db_init_native.dart'
    if (dart.library.js_interop) 'services/db_init_web.dart';
import 'services/log_buffer.dart';
import 'services/local_notification_service.dart';
import 'services/deep_link_service.dart';
import 'widgets/profile_installation_dialog.dart';
import 'plugins/plugin_manager.dart';

import 'services/physical_sim_slot_service.dart';
import 'services/remote_gateway_service.dart';
import 'services/sentry_scrubber.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'pages/reminder_details_page.dart';
import 'pages/card_ledger_page.dart';
import 'pages/glass_preview_page.dart';
import 'pages/main_tab_screen.dart';
import 'vowifi/inbox_page.dart';
import 'vowifi/vowifi_auto_restore.dart';
import 'vowifi/vowifi_console_page.dart';

import 'utils/migration_helper.dart';
import 'utils/locale_utils.dart';
import 'utils/swallowed_error.dart';

import 'utils/platform_adapter.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

const String _sentryDsn = String.fromEnvironment('SENTRY_DSN');
const String _sentryTracesSampleRateValue = String.fromEnvironment(
  'SENTRY_TRACES_SAMPLE_RATE',
  defaultValue: '0.0',
);
final double _sentryTracesSampleRate =
    double.tryParse(_sentryTracesSampleRateValue) ?? 0.0;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Only query PackageInfo before startup when a Sentry DSN is actually wired;
  // standard builds skip this synchronous platform channel round-trip.
  var isCandidate = false;
  if (_sentryDsn.isNotEmpty) {
    var version = '';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (error) {
      Logger.root.info('package info unavailable: $error');
    }
    final versionParts = version.split('.');
    isCandidate = versionParts.length >= 3 && versionParts[2] != '0';
  }

  if (isCandidate && _sentryDsn.isNotEmpty) {
    await SentryFlutter.init((options) {
      options.dsn = _sentryDsn;
      options.tracesSampleRate = _sentryTracesSampleRate;
      SentryScrubber.configure(options);
    }, appRunner: () => _runMain());
  } else {
    await _runMain();
  }
}

Future<void> _runMain() async {
  // Initialize synchronous services up-front so logs from later async work are captured.
  Logger.root.level = kDebugMode ? Level.ALL : Level.INFO;
  LogBuffer().init(); // Start buffering logs
  unawaited(LogBuffer().startFileLogging()); // Keep this run's full log on disk
  Logger.root.onRecord.listen((record) {
    if (kDebugMode) {
      print(
        '${record.level.name}: ${record.time}: ${record.loggerName}: ${record.message}',
      );
    }
  });

  // Stage 1: hydrate only essential prefs, flavor, package identity, and tabs
  // in parallel so runApp renders the first frame without waiting on Keystore
  // decryption, OTBridge/Root probes, or SQLite/notification startup.
  await AppSettings().initEssential();

  // Plugin availability depends on the resolved build flavor.
  PluginManager();
  DeepLinkService().init();

  runApp(const MyApp());

  // Stage 2: schedule on the event loop via Timer.run (NOT addPostFrameCallback!)
  // so headless background FlutterEngine boots (e.g. BOOT_COMPLETED / watchdog
  // RemoteGatewayForegroundService without an attached Activity surface) still
  // run DB init, Keystore decryption, migrations, and gateway auto-resume.
  Timer.run(() {
    unawaited(runPostStartupServices());
  });
}

@visibleForTesting
Future<void> runPostStartupServices({
  Future<Object?> Function()? initDatabase,
  Future<void> Function()? deferredSettingsInit,
  Future<void> Function()? notificationInit,
  Future<void> Function()? runMigration,
  Future<void> Function()? resumeGateway,
  Future<void> Function()? restoreVoWifi,
}) async {
  final startupLog = Logger('Startup');
  try {
    try {
      await (initDatabase ?? initDb)();
    } catch (e, st) {
      logSwallowed(startupLog, 'initDb', e, st);
    }

    await Future.wait<void>([
      () async {
        try {
          await (deferredSettingsInit ?? AppSettings().ensureDeferredInit)();
        } catch (e, st) {
          logSwallowed(startupLog, 'AppSettings.ensureDeferredInit', e, st);
        }
      }(),
      () async {
        try {
          await (notificationInit ?? LocalNotificationService().init)();
        } catch (e, st) {
          logSwallowed(startupLog, 'LocalNotificationService.init', e, st);
        }
      }(),
      () async {
        try {
          await (runMigration ?? MigrationHelper.performMigration)();
        } catch (e, st) {
          logSwallowed(startupLog, 'MigrationHelper.performMigration', e, st);
        }
      }(),
    ]);
  } finally {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pendingPhysicalTemp = prefs.getString('physical_sim_temp_session_v1');
      if (pendingPhysicalTemp != null && pendingPhysicalTemp.trim().isNotEmpty) {
        await PhysicalSimSlotService.instance.ensureInitialized();
      }
    } catch (e, st) {
      logSwallowed(
        startupLog,
        'PhysicalSimSlotService.restorePersistedTempSession',
        e,
        st,
      );
    }
    try {
      await (resumeGateway ?? RemoteGatewayService.instance.resumeIfEnabled)();
    } catch (e, st) {
      logSwallowed(startupLog, 'RemoteGatewayService.resumeIfEnabled', e, st);
    }
    try {
      await (restoreVoWifi ?? VoWifiAutoRestoreService.instance.restoreIfDesired)();
    } catch (e, st) {
      logSwallowed(startupLog, 'VoWifiAutoRestoreService.restoreIfDesired', e, st);
    }
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static final Logger _log = Logger('MyApp');
  StreamSubscription<String?>? _payloadSub;
  StreamSubscription<ForegroundNotification>? _foregroundNotifSub;

  @override
  void initState() {
    super.initState();
    // Listen for notification clicks
    _payloadSub = LocalNotificationService().payloadStream.listen((payload) {
      if (payload != null) {
        _handleNotificationPayload(payload);
      }
    });

    // Listen for foreground notifications to show in-app
    _foregroundNotifSub = LocalNotificationService().foregroundNotificationStream.listen((
      notification,
    ) {
      final messenger = scaffoldMessengerKey.currentState;
      final navContext = navigatorKey.currentContext;
      if (messenger != null && navContext != null && navContext.mounted) {
        final tokens = PilotThemeTokens.of(navContext);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.mediumRadius),
              side: BorderSide(color: tokens.border),
            ),
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            backgroundColor: tokens.isDark
                ? tokens.surfaceElevated
                : tokens.surface,
            duration: const Duration(seconds: 4),
            content: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tokens.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.notifications_active_rounded,
                    color: tokens.primary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (notification.title != null)
                        Text(
                          notification.title!,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                      if (notification.body != null)
                        Text(
                          notification.body!,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            action: notification.payload != null
                ? SnackBarAction(
                    label:
                        Localizations.localeOf(
                          navContext,
                        ).languageCode.startsWith('zh')
                        ? "查看"
                        : "VIEW",
                    onPressed: () {
                      // Reuse the notification tap logic
                      _handleNotificationPayload(notification.payload!);
                    },
                  )
                : null,
          ),
        );
      }
    });

    // Listen for Pending LPAs
    DeepLinkService().pendingLpa.addListener(_onPendingLpaChanged);
    // Check initial state
    _onPendingLpaChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final payload = await LocalNotificationService().getLaunchPayload();
        if (mounted && payload != null) _handleNotificationPayload(payload);
      } catch (_) {
        _log.warning('Could not read the notification launch action');
      }
    });
  }

  @override
  void dispose() {
    _payloadSub?.cancel();
    _foregroundNotifSub?.cancel();
    DeepLinkService().pendingLpa.removeListener(_onPendingLpaChanged);
    super.dispose();
  }

  bool _isShowingLpaDialog = false;

  void _onPendingLpaChanged() async {
    if (_isShowingLpaDialog) return;
    final initialCode = DeepLinkService().pendingLpa.value;
    if (initialCode == null) return;

    _isShowingLpaDialog = true;
    try {
      // Wait briefly for startup navigation stability, then re-verify pending LPA.
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      final code = DeepLinkService().pendingLpa.value;
      final navContext = navigatorKey.currentState?.context;
      if (code == null || navContext == null || !navContext.mounted) return;

      await showDialog<void>(
        context: navContext,
        barrierDismissible: false,
        builder: (context) => ProfileInstallationDialog(lpaCode: code),
      );
    } finally {
      _isShowingLpaDialog = false;
    }
    final remaining = DeepLinkService().pendingLpa.value;
    if (mounted && remaining != null && remaining != initialCode) {
      _onPendingLpaChanged();
    }
  }

  void _handleNotificationPayload(String payload) {
    try {
      final Map<String, dynamic> data = jsonDecode(payload);
      if (data['type'] == 'vowifi_sms') {
        final lineKey = data['lineKey'];
        if (PlatformX.isIOS) {
          if (lineKey is! String || lineKey.isEmpty) return;
          navigatorKey.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) => VoWifiInboxPage(lineKey: lineKey),
            ),
          );
          return;
        }
        if (PlatformX.isAndroid) {
          navigatorKey.currentState?.push(
            MaterialPageRoute<void>(
              builder: (_) => VoWifiConsolePage(
                initialTab: 1,
                profileIccid: lineKey is String && lineKey.isNotEmpty
                    ? lineKey
                    : null,
              ),
            ),
          );
          return;
        }
      }
      if (data['type'] == 'keepalive_due') {
        navigatorKey.currentState?.push(
          MaterialPageRoute<void>(
            builder: (_) => const CardLedgerPage(initialTab: 0),
          ),
        );
        return;
      }
      final String? iccid = data['iccid'];
      final String? eid = data['eid'];

      if (iccid != null && navigatorKey.currentState != null) {
        navigatorKey.currentState!.push(
          MaterialPageRoute(
            builder: (context) =>
                ReminderDetailsPage(iccid: iccid, eid: eid ?? ''),
          ),
        );
      }
    } catch (e) {
      _log.warning("Error parsing notification payload: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return const _AppSettingsScope();
  }
}

/// Rebuilds when AppSettings fields that affect MaterialApp
/// (themeMode, themeType, locale) change.
class _AppSettingsScope extends StatefulWidget {
  const _AppSettingsScope();

  @override
  State<_AppSettingsScope> createState() => _AppSettingsScopeState();
}

class _AppSettingsScopeState extends State<_AppSettingsScope> {
  late ThemeMode _themeMode;
  late AppThemeType _themeType;
  late RoamThemePreset _themePreset;
  late bool _enableGlassUi;
  late bool _developerModeEnabled;
  String? _locale;

  @override
  void initState() {
    super.initState();
    final s = AppSettings();
    _themeMode = s.themeMode;
    _themeType = s.themeType;
    _themePreset = s.themePreset;
    _enableGlassUi = s.enableGlassUi;
    _developerModeEnabled = s.developerModeEnabled;
    _locale = s.locale;
    s.addListener(_onChange);
  }

  @override
  void dispose() {
    AppSettings().removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final s = AppSettings();
    if (s.themeMode != _themeMode ||
        s.themeType != _themeType ||
        s.themePreset != _themePreset ||
        s.enableGlassUi != _enableGlassUi ||
        s.developerModeEnabled != _developerModeEnabled ||
        s.locale != _locale) {
      setState(() {
        _themeMode = s.themeMode;
        _themeType = s.themeType;
        _themePreset = s.themePreset;
        _enableGlassUi = s.enableGlassUi;
        _developerModeEnabled = s.developerModeEnabled;
        _locale = s.locale;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final resolvedLocale = localeFromPreference(_locale);
    return MaterialApp(
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: AppConfig.appName,
      theme: AppTheme.theme(false),
      darkTheme: AppTheme.theme(true),
      themeMode: _themeMode,
      locale: resolvedLocale,
      // `--dart-define=GLASS_PREVIEW=1` is additionally gated on Developer Mode
      // so production users never land on the legacy un-tokenized preview page.
      home: (const bool.fromEnvironment('GLASS_PREVIEW') &&
              _developerModeEnabled)
          ? const GlassPreviewPage()
          : const MainTabScreen(),
      routes: PluginManager().allRoutes,
      debugShowCheckedModeBanner: false,
      // Gently cap extreme OS font scales (e.g. 1.25x–1.5x on high-DPI phones)
      // so AppBars, tabs, chips, and two-column buttons stay readable without
      // clipping while still respecting larger accessibility font preferences.
      builder: (context, child) {
        return MediaQuery.withClampedTextScaling(
          minScaleFactor: 0.85,
          maxScaleFactor: 1.35,
          child: child ?? const SizedBox.shrink(),
        );
      },
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: resolveSupportedLocale,
    );
  }
}
