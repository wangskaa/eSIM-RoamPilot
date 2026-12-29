import 'dart:async';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../l10n/app_localizations.dart';
import '../../services/local_notification_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/common/simple_dialog_container.dart';
import '../../widgets/styled_header_scaffold.dart';
import '../scheduled_notifications_page.dart';
import '../tag_manager_page.dart';

class TagsAndRemindersPage extends StatefulWidget {
  const TagsAndRemindersPage({super.key});

  @override
  State<TagsAndRemindersPage> createState() => _TagsAndRemindersPageState();
}

class _TagsAndRemindersPageState extends State<TagsAndRemindersPage> {
  bool _notificationsEnabled = false;
  bool _permissionCheckFailed = false;
  Timer? _countdownTimer;
  final ValueNotifier<int> _countdownNotifier = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _checkPermission();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _countdownNotifier.dispose();
    super.dispose();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _checkPermission() async {
    final isUnsupportedPlatform =
        !kIsWeb && (defaultTargetPlatform == TargetPlatform.linux);

    if (isUnsupportedPlatform) {
      if (mounted) {
        setState(() {
          _permissionCheckFailed = true;
          _notificationsEnabled = false;
        });
      }
      return;
    }

    try {
      bool enabled = false;
      if (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.android) {
        enabled = await LocalNotificationService().checkPermission();
      } else {
        final status = await Permission.notification.status;
        enabled = status.isGranted || status.isProvisional;
      }

      if (mounted) {
        setState(() {
          _notificationsEnabled = enabled;
          _permissionCheckFailed = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _permissionCheckFailed = true;
          _notificationsEnabled = false;
        });
      }
    }
  }

  Future<void> _requestPermission() async {
    try {
      final l10n = AppLocalizations.of(context)!;
      final status = await Permission.notification.request();
      if (mounted) {
        setState(() {
          _notificationsEnabled = status.isGranted;
        });
      }

      if (mounted && status.isPermanentlyDenied) {
        final tokens = PilotThemeTokens.of(context);
        await showDialog<void>(
          context: context,
          builder: (dialogCtx) => SimpleDialogContainer(
            title: l10n.permissionsRequired,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogCtx),
            primaryActionLabel: l10n.openSettings,
            onPrimaryAction: () {
              openAppSettings();
              Navigator.pop(dialogCtx);
            },
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                l10n.notificationsDisabledMessage,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
        );
      }
    } catch (e) {
      await LocalNotificationService().init();
      if (mounted) {
        setState(() {
          _permissionCheckFailed = true;
          _notificationsEnabled = false;
        });
      }
    }
  }

  void _startScheduledTest() async {
    if (!_notificationsEnabled && !_permissionCheckFailed) {
      await _requestPermission();
      if (!mounted) return;
      if (!_notificationsEnabled && !_permissionCheckFailed) return;
    }
    if (!mounted) return;

    _countdownNotifier.value = 5;

    unawaited(LocalNotificationService().scheduleTestReminder());

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdownNotifier.value > 0) {
        _countdownNotifier.value = _countdownNotifier.value - 1;
      } else {
        _countdownTimer?.cancel();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        final isZh = _isZh(context);
        final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

        return StyledHeaderScaffold(
          title: l10n.tagsAndReminders,
          subtitle: isZh
              ? '管理多卡分组标签与本地周期到期提醒推送'
              : l10n.tagRemindersSubtitle,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 450).floor().clamp(1, 10);

              final List<Widget> sections = [
                _buildSection(
                  context,
                  title: l10n.general,
                  children: [
                    _buildTagManagerTile(context, isZh),
                    _buildTagRemindersSwitcher(context),
                  ],
                ),
                if (AppSettings().enableScheduledNotifications)
                  _buildSection(
                    context,
                    title: l10n.notifications,
                    children: [
                      _buildPermissionStatusTile(context, isZh),
                      _buildTestNotificationTile(context, isZh),
                      _buildViewScheduledRemindersTile(context),
                    ],
                  ),
              ];

              return MasonryGridView.count(
                padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
                crossAxisCount: colCount,
                mainAxisSpacing: 20,
                crossAxisSpacing: 20,
                itemCount: sections.length,
                itemBuilder: (context, index) => sections[index],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            title.toUpperCase(),
            style: AppTheme.defaultFont(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: tokens.textSecondary,
              letterSpacing: 1.0,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            child: Column(
              children: [
                for (int i = 0; i < children.length; i++) ...[
                  RepaintBoundary(child: children[i]),
                  if (i < children.length - 1) _buildDivider(context),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDivider(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Divider(height: 1, indent: 66, color: tokens.borderSubtle);
  }

  Widget _buildResponsiveTile(
    BuildContext context, {
    required Widget icon,
    required String title,
    String? subtitle,
    required Widget child,
    VoidCallback? onTap,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 13,
    ),
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              icon,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.defaultFont(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.15,
                        color: tokens.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppTheme.defaultFont(
                          fontSize: 12,
                          height: 1.35,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              child,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCustomSwitch(
    BuildContext context,
    bool value,
    Function(bool) onChanged, {
    bool enabled = true,
  }) {
    return PilotSwitch(value: value, onChanged: enabled ? onChanged : null);
  }

  Widget _buildTagManagerTile(BuildContext context, bool isZh) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.label_rounded,
        tone: tokens.violet,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.tagManager,
      subtitle: isZh ? '查看、检索与批量管理卡片标签' : 'View and search profile tags',
      child: Icon(Icons.chevron_right_rounded, color: tokens.textTertiary),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const TagManagerPage()),
      ),
    );
  }

  Widget _buildTagRemindersSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.timer_rounded,
        tone: tokens.gold,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.tagReminders,
      subtitle: l10n.tagRemindersSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableScheduledNotifications,
        (v) => settings.setEnableScheduledNotifications(v),
      ),
      onTap: () => settings.setEnableScheduledNotifications(
        !settings.enableScheduledNotifications,
      ),
    );
  }

  Widget _buildPermissionStatusTile(BuildContext context, bool isZh) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final tone = _notificationsEnabled ? tokens.success : tokens.warning;

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: _notificationsEnabled
            ? Icons.notifications_active_outlined
            : Icons.notifications_off_outlined,
        tone: tone,
        size: 36,
        iconSize: 18,
      ),
      title: isZh ? '系统通知权限' : 'Notification Permission',
      subtitle: _notificationsEnabled
          ? l10n.permissionsActive
          : (_permissionCheckFailed
                ? l10n.couldNotVerifyStatus
                : l10n.permissionsRequired),
      child: _notificationsEnabled
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: tokens.semanticPillDecoration(
                tokens.success,
                radius: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    color: tokens.success,
                    size: 14,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isZh ? '已授权' : 'Active',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: tokens.success,
                    ),
                  ),
                ],
              ),
            )
          : FilledButton.tonal(
              onPressed: _requestPermission,
              style: FilledButton.styleFrom(
                minimumSize: const Size(64, 38),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                ),
              ),
              child: Text(
                l10n.enable,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
      onTap: _notificationsEnabled ? null : _requestPermission,
    );
  }

  Widget _buildTestNotificationTile(BuildContext context, bool isZh) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: _countdownNotifier,
        builder: (context, countdownSeconds, _) => _buildResponsiveTile(
          context,
          icon: PilotIconBox(
            icon: Icons.science_rounded,
            tone: tokens.cyan,
            size: 36,
            iconSize: 18,
          ),
          title: l10n.testNotification,
          subtitle: countdownSeconds > 0
              ? (isZh
                    ? '$countdownSeconds 秒后发送测试提醒…'
                    : 'Sending in $countdownSeconds seconds...')
              : (isZh
                    ? '发送 5 秒延迟通知验证系统推送通道'
                    : 'Verify notification delivery'),
          child: countdownSeconds > 0
              ? SizedBox(
                  width: 32,
                  height: 32,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: countdownSeconds / 5.0,
                          strokeWidth: 2.4,
                          backgroundColor: tokens.border.withValues(
                            alpha: 0.45,
                          ),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            tokens.primary,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '$countdownSeconds',
                            style: tokens.tabularStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: tokens.primary,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tokens.surfaceActive,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: tokens.borderActive.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: tokens.primary,
                    size: 20,
                  ),
                ),
          onTap: countdownSeconds > 0 ? null : _startScheduledTest,
        ),
      ),
    );
  }

  Widget _buildViewScheduledRemindersTile(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.list_alt_rounded,
        tone: tokens.secondary,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.viewScheduledReminders,
      subtitle: l10n.viewScheduledRemindersSubtitle,
      child: Icon(Icons.chevron_right_rounded, color: tokens.textTertiary),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => const ScheduledNotificationsPage(),
        ),
      ),
    );
  }
}
