import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    as fln;
import 'package:logging/logging.dart';
import '../services/profile_metadata_service.dart';
import '../services/operator_icon_service.dart';
import '../utils/profile_tag_utils.dart';
import '../utils/iccid_formatter.dart';
import 'dart:math';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'card_ledger_service.dart';
import 'dart:async';
import '../utils/platform_adapter.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../utils/locale_utils.dart';

class LocalNotificationService {
  static final LocalNotificationService _instance =
      LocalNotificationService._internal();
  factory LocalNotificationService() => _instance;
  LocalNotificationService._internal();

  @visibleForTesting
  LocalNotificationService.forTesting();

  final fln.FlutterLocalNotificationsPlugin _notificationsPlugin =
      fln.FlutterLocalNotificationsPlugin();
  final Logger _log = Logger('LocalNotificationService');
  bool _initialized = false;
  Future<void>? _initialization;

  // Stream for notification taps
  final _payloadController = StreamController<String?>.broadcast();
  Stream<String?> get payloadStream => _payloadController.stream;

  // Stream for notifications received while in foreground
  final _foregroundNotificationController =
      StreamController<ForegroundNotification>.broadcast();
  Stream<ForegroundNotification> get foregroundNotificationStream =>
      _foregroundNotificationController.stream;

  Future<void> init() {
    if (_initialized) return Future<void>.value();
    return _initialization ??= _initialize().whenComplete(() {
      _initialization = null;
    });
  }

  Future<void> _initialize() async {
    const fln.AndroidInitializationSettings initializationSettingsAndroid =
        fln.AndroidInitializationSettings('@mipmap/ic_launcher');

    final fln.DarwinInitializationSettings initializationSettingsDarwin =
        fln.DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        );

    // Required when targeting Windows, otherwise the plugin throws at runtime.
    //
    // Note: appUserModelId should be stable and match your app's identity.
    // guid can be any stable GUID (generate your own if you fork/rename).
    const fln.WindowsInitializationSettings initializationSettingsWindows =
        fln.WindowsInitializationSettings(
          appName: 'SimPilot',
          appUserModelId: 'io.github.wangskaa.esimroampilot',
          guid: '7a9e3c1b-4d2f-4e8a-9c5b-1f8e2d6a4b3c',
        );

    // Harmless on Windows/macOS/iOS; useful if Linux desktop is enabled later.
    const fln.LinuxInitializationSettings initializationSettingsLinux =
        fln.LinuxInitializationSettings(defaultActionName: 'Open');

    final fln.InitializationSettings initializationSettings =
        fln.InitializationSettings(
          android: initializationSettingsAndroid,
          iOS: initializationSettingsDarwin,
          macOS: initializationSettingsDarwin,
          windows: initializationSettingsWindows,
          linux: initializationSettingsLinux,
        );

    await _notificationsPlugin.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (details) {
        _log.info('Notification opened');
        _payloadController.add(details.payload);
      },
    );

    _initialized = true;
    _log.info('LocalNotificationService initialized');
  }

  /// Ask from the Connect action; delivery never prompts for authorization.
  Future<bool> requestVoWifiSmsPermission() async {
    if (kIsWeb) return false;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await init();
      return await _notificationsPlugin
              .resolvePlatformSpecificImplementation<
                fln.IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: false, sound: true) ??
          false;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      await init();
      try {
        final granted = await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
              fln.AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
        if (granted != null) return granted;
      } catch (e) {
        _log.fine('Android VoWiFi SMS notification permission skipped: $e');
      }
      return checkPermission();
    }
    return false;
  }

  Future<String?> getLaunchPayload() async {
    if (kIsWeb) return null;
    await init();
    final launch = await _notificationsPlugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch?.notificationResponse?.payload
        : null;
  }

  /// Presentation of an already committed SMS, without its sender or content.
  Future<void> showVoWifiSms({
    required int messageId,
    required String lineKey,
  }) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.android)) {
      return;
    }
    await init();
    final locale = resolveSupportedLocale(
      localeFromPreference(AppSettings().locale) ??
          PlatformDispatcher.instance.locale,
      AppLocalizations.supportedLocales,
    );
    final l10n = await AppLocalizations.delegate.load(locale);
    final isZh = locale.languageCode.startsWith('zh');
    await _notificationsPlugin.show(
      // Existing reminder IDs are below 100,000.
      id: 0x40000000 | (messageId & 0x3fffffff),
      title: l10n.voWifiNewWiFiSMS,
      body: l10n.voWifiOpenToReadYourMessage,
      notificationDetails: fln.NotificationDetails(
        android: fln.AndroidNotificationDetails(
          'vowifi_sms_channel',
          isZh ? 'VoWiFi 短信通知' : 'VoWiFi Messages',
          channelDescription: isZh
              ? '收到 Wi-Fi 通话短信时的提醒通知'
              : 'Incoming Wi-Fi Calling SMS alerts',
          importance: fln.Importance.high,
          priority: fln.Priority.high,
        ),
        iOS: const fln.DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          presentBadge: false,
          threadIdentifier: 'vowifi.sms',
        ),
      ),
      payload: jsonEncode({'type': 'vowifi_sms', 'lineKey': lineKey}),
    );
  }

  Future<bool> checkPermission() async {
    if (kIsWeb) return false;
    if (PlatformX.isIOS) {
      // Use permission_handler for status check first as it is more reliable for just checking
      final status = await Permission.notification.status;
      if (status.isGranted || status.isProvisional) {
        return true;
      }

      // Fallback: If not definitively granted, try requesting via the plugin
      if (PlatformX.isIOS) {
        final res = await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
              fln.IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true);
        return res ?? false;
      } else {
        final res = await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
              fln.MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true);
        return res ?? false;
      }
    } else if (PlatformX.isAndroid) {
      try {
        final status = await Permission.notification.status;
        if (status.isGranted) return true;
        return await _notificationsPlugin
                .resolvePlatformSpecificImplementation<
                  fln.AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      } catch (e) {
        // Headless boot/upgrade (MY_PACKAGE_REPLACED / BOOT_COMPLETED) starts
        // the cached FlutterEngine before any Activity attaches, so
        // requestNotificationsPermission() throws NPE on a null Activity.
        _log.fine('Skipping Android notification permission request: $e');
        return false;
      }
    }
    return true;
  }

  Future<void> scheduleTestReminder() async {
    try {
      if (!_initialized) await init();

      final profiles = await ProfileMetadataService.getInstance().then(
        (s) => s.getAllProfiles(),
      );
      if (profiles.isEmpty) {
        _log.warning('No profiles found for test reminder');
        return;
      }

      // Pick random profile
      final random = Random();
      final profile = profiles[random.nextInt(profiles.length)];

      // Find DateTag
      String content = "No date tag found";
      DateTag? dateTag;

      for (final tagStr in profile.tags) {
        final tag = ProfileTag.parse(tagStr);
        if (tag is DateTag) {
          dateTag = tag;
          content = tag.note ?? "Expiry Date: ${tag.displayDate}";
          break;
        }
      }

      // If no date tag, maybe fallback to text tag or generic
      if (dateTag == null) {
        for (final tagStr in profile.tags) {
          final tag = ProfileTag.parse(tagStr);
          if (tag is TextTag) {
            content = "Tag: ${tag.text}";
            break;
          }
        }
      }

      if (dateTag == null && content == "No date tag found") {
        content = "ICCID: ${IccidFormatter.forDisplay(profile.iccid)}";
      }

      // final scheduledTime = tz.TZDateTime.now(tz.local).add(const Duration(seconds: 5)); // Removed

      fln.AndroidNotificationDetails? androidDetails;

      // Fetch icon from OperatorIconService
      Uint8List? iconBytes;
      if (profile.mcc != null && profile.mnc != null) {
        final b64 = await OperatorIconService().getIcon(
          mcc: profile.mcc!,
          mnc: profile.mnc!,
          gid1: profile.gid1,
          gid2: profile.gid2,
        );
        if (b64 != null && b64.isNotEmpty) {
          try {
            iconBytes = base64Decode(b64);
          } catch (_) {}
        }
      }

      if (iconBytes != null) {
        final fln.ByteArrayAndroidBitmap largeIcon = fln.ByteArrayAndroidBitmap(
          iconBytes,
        );
        androidDetails = fln.AndroidNotificationDetails(
          'reminders_channel',
          'Tag Reminders',
          channelDescription: 'Reminders for eSIM expiry/events',
          importance: fln.Importance.max,
          priority: fln.Priority.high,
          largeIcon: largeIcon,
          styleInformation: fln.BigTextStyleInformation(content),
        );
      } else {
        androidDetails = fln.AndroidNotificationDetails(
          'reminders_channel',
          'Tag Reminders',
          channelDescription: 'Reminders for eSIM expiry/events',
          importance: fln.Importance.max,
          priority: fln.Priority.high,
          styleInformation: fln.BigTextStyleInformation(content),
        );
      }

      const fln.DarwinNotificationDetails iosDetails =
          fln.DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          );

      final fln.NotificationDetails platformDetails = fln.NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
        macOS: iosDetails,
      );

      // Use Future.delayed + show instead of zonedSchedule to avoid timezone dependency
      Future.delayed(const Duration(seconds: 5), () async {
        try {
          await _notificationsPlugin.show(
            id: random.nextInt(100000), // ID
            title: profile.displayName,
            body: content,
            notificationDetails: platformDetails,
            payload: jsonEncode({
              'iccid': profile.iccid,
              'eid': profile.eid ?? '',
            }),
          );
          _log.info('Showing test reminder for ${profile.displayName}');

          // Notify listeners for in-app display (foreground)
          _foregroundNotificationController.add(
            ForegroundNotification(
              title: profile.displayName,
              body: content,
              payload: jsonEncode({
                'iccid': profile.iccid,
                'eid': profile.eid ?? '',
              }),
            ),
          );
        } catch (e) {
          _log.severe('Failed to show delayed test reminder: $e');
        }
      });

      _log.info('Scheduled test reminder for ${profile.displayName} in 5s');
    } catch (e) {
      _log.severe('Failed to schedule test reminder: $e');
    }
  }

  /// Checks keep-alive ledger deadlines once per calendar day and surfaces a
  /// local notification when any SIM/eSIM is expired or due within 7 days.
  Future<void> notifyDueKeepAlivesIfNeeded() async {
    if (kIsWeb || !AppSettings().enableScheduledNotifications) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final todayKey =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      if (prefs.getString('keepalive_last_notified_day') == todayKey) {
        return;
      }
      final ledgers = await CardLedgerService().listLedgers();
      final urgent = <ProfileLedgerEntry>[];
      var expiredCount = 0;
      for (final entry in ledgers) {
        final days = entry.daysUntilExpiry(now: now);
        if (days != null && days <= 7) {
          urgent.add(entry);
          if (days < 0) expiredCount++;
        }
      }
      if (urgent.isEmpty) return;

      await init();
      final names = urgent
          .take(3)
          .map((e) {
            final label = (e.displayLabel?.trim().isNotEmpty ?? false)
                ? e.displayLabel!.trim()
                : e.iccid;
            final days = e.daysUntilExpiry(now: now)!;
            final tag = days < 0
                ? '已过期 ${-days} 天'
                : (days == 0 ? '今日到期' : '剩 $days 天');
            return '$label ($tag)';
          })
          .join('、');
      final extra = urgent.length > 3 ? ' 等 ${urgent.length} 张卡' : '';
      final title = expiredCount > 0
          ? '⚠️ 有 $expiredCount 张海外卡保号已过期'
          : '📅 ${urgent.length} 张海外卡近期需保号';
      final body = '$names$extra。点击进入保号账本或拉起 VoWiFi 完成保号。';

      const androidDetails = fln.AndroidNotificationDetails(
        'reminders_channel',
        'Tag Reminders',
        channelDescription: 'Reminders for eSIM expiry/events',
        importance: fln.Importance.high,
        priority: fln.Priority.high,
      );
      const darwinDetails = fln.DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      await _notificationsPlugin.show(
        id: 98001,
        title: title,
        body: body,
        notificationDetails: const fln.NotificationDetails(
          android: androidDetails,
          iOS: darwinDetails,
          macOS: darwinDetails,
        ),
        payload: jsonEncode({'type': 'keepalive_due'}),
      );
      await prefs.setString('keepalive_last_notified_day', todayKey);
    } catch (e) {
      _log.fine('Keep-alive due notification skipped: $e');
    }
  }

  void close() {
    _payloadController.close();
    _foregroundNotificationController.close();
  }
}

class ForegroundNotification {
  final String? title;
  final String? body;
  final String? payload;

  ForegroundNotification({this.title, this.body, this.payload});
}
