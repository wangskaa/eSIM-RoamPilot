import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'database_service.dart';
import '../utils/profile_tag_utils.dart';
import '../settings/app_settings.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../theme/app_theme.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

class ScheduledNotification {
  final String text;
  final DateTime scheduledDate;
  final String iccid;
  final DateTime lastUpdated;
  final String? eid;

  ScheduledNotification({
    required this.text,
    required this.scheduledDate,
    required this.iccid,
    required this.lastUpdated,
    this.eid,
  });

  Map<String, dynamic> toMap() => {
    'text': text,
    'scheduledDate': _toMidnight(scheduledDate).millisecondsSinceEpoch,
    'iccid': iccid,
    'lastUpdated': lastUpdated.millisecondsSinceEpoch,
    'eid': eid,
  };

  factory ScheduledNotification.fromMap(Map<String, dynamic> map) =>
      ScheduledNotification(
        text: map['text'] as String,
        scheduledDate: DateTime.fromMillisecondsSinceEpoch(
          map['scheduledDate'] as int,
        ),
        iccid: map['iccid'] as String,
        lastUpdated: DateTime.fromMillisecondsSinceEpoch(
          map['lastUpdated'] as int,
        ),
        eid: map['eid'] as String?,
      );

  static DateTime _toMidnight(DateTime dt) {
    return DateTime(dt.year, dt.month, dt.day);
  }
}

class TagNotificationService {
  static final TagNotificationService _instance =
      TagNotificationService._internal();
  factory TagNotificationService() => _instance;
  TagNotificationService._internal();

  static const String _tableName = 'scheduled_notifications';

  Future<void> upsertNotification(ScheduledNotification notif) async {
    final db = await DatabaseService().database;
    await db.insert(
      _tableName,
      notif.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteNotification(String text, DateTime date) async {
    final db = await DatabaseService().database;
    final midnight = DateTime(
      date.year,
      date.month,
      date.day,
    ).millisecondsSinceEpoch;
    await db.delete(
      _tableName,
      where: 'text = ? AND scheduledDate = ?',
      whereArgs: [text, midnight],
    );
  }

  Future<ScheduledNotification?> getNotification(
    String text,
    DateTime date,
  ) async {
    final db = await DatabaseService().database;
    final midnight = DateTime(
      date.year,
      date.month,
      date.day,
    ).millisecondsSinceEpoch;
    final results = await db.query(
      _tableName,
      where: 'text = ? AND scheduledDate = ?',
      whereArgs: [text, midnight],
      limit: 1,
    );
    if (results.isEmpty) return null;
    return ScheduledNotification.fromMap(results.first);
  }

  Future<List<ScheduledNotification>> getAllNotifications() async {
    final db = await DatabaseService().database;
    final results = await db.query(_tableName, orderBy: 'scheduledDate ASC');
    return results.map((m) => ScheduledNotification.fromMap(m)).toList();
  }

  Future<void> promptAndSchedule(
    BuildContext context,
    String iccid,
    DateTag tag, {
    String? profileName,
    String? profileNickname,
    String? regionCode,
  }) async {
    if (!AppSettings().enableScheduledNotifications) return;

    final tagLabel = tag.note ?? tag.raw;
    final existing = await getNotification(tagLabel, tag.date);
    if (existing != null) return; // Already scheduled for this text/date

    if (!context.mounted) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    // Use cleaned nickname (without tags) or fallback to name
    String profileLabel = "";
    if (profileNickname != null && profileNickname.isNotEmpty) {
      final cleanedNickname = ProfileTagUtils.parse(
        profileNickname,
        regionCode: regionCode,
      ).displayName;
      if (cleanedNickname.isNotEmpty) {
        profileLabel = cleanedNickname;
      }
    }
    if (profileLabel.isEmpty && profileName != null && profileName.isNotEmpty) {
      profileLabel = profileName;
    }

    // Display raw tag in quotes if no note
    final displayTag = tag.note ?? '"${tag.raw}"';
    final dateStr = DateFormat('yyyy-MM-dd').format(tag.date.toLocal());

    final confirmed = await _showPrompt(
      context,
      isZh ? "添加日程提醒" : "Schedule Reminder",
      isZh
          ? "是否为${profileLabel.isNotEmpty ? '「$profileLabel」的' : ''}标签 $displayTag 添加 $dateStr 的到期提醒通知？"
          : "Would you like to schedule a notification for $displayTag${profileLabel.isNotEmpty ? ' for $profileLabel' : ''} on $dateStr?",
    );

    if (confirmed == true) {
      if (context.mounted) {
        await _ensurePermissions(context);
      }

      await upsertNotification(
        ScheduledNotification(
          text: tagLabel,
          scheduledDate: tag.date,
          iccid: iccid,
          lastUpdated: DateTime.now(),
        ),
      );
    }
  }

  Future<void> promptAndReschedule(
    BuildContext context,
    String iccid,
    DateTag? oldTag,
    DateTag newTag, {
    String? profileName,
    String? profileNickname,
    String? regionCode,
  }) async {
    if (!AppSettings().enableScheduledNotifications) return;
    if (oldTag != null && oldTag.raw == newTag.raw) return;

    // Only prompt if there are scheduled ones for the old tag (per requirement)
    final oldTagLabel = oldTag?.note ?? oldTag?.raw ?? "Expiry";
    final existingOld = oldTag != null
        ? await getNotification(oldTagLabel, oldTag.date)
        : null;

    if (existingOld == null) {
      // If no old one, just offer to schedule the new one
      if (context.mounted) {
        await promptAndSchedule(
          context,
          iccid,
          newTag,
          profileName: profileName,
          profileNickname: profileNickname,
          regionCode: regionCode,
        );
      }
      return;
    }

    if (!context.mounted) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    // Use cleaned nickname (without tags) or fallback to name
    String profileLabel = "";
    if (profileNickname != null && profileNickname.isNotEmpty) {
      final cleanedNickname = ProfileTagUtils.parse(
        profileNickname,
        regionCode: regionCode,
      ).displayName;
      if (cleanedNickname.isNotEmpty) {
        profileLabel = cleanedNickname;
      }
    }
    if (profileLabel.isEmpty && profileName != null && profileName.isNotEmpty) {
      profileLabel = profileName;
    }

    // Display raw tag in quotes if no note
    final displayTag = newTag.note ?? '"${newTag.raw}"';
    final newTagLabel = newTag.note ?? newTag.raw;
    final dateStr = DateFormat('yyyy-MM-dd').format(newTag.date.toLocal());

    final confirmed = await _showPrompt(
      context,
      isZh ? "更新日程提醒" : "Update Reminder",
      isZh
          ? "${profileLabel.isNotEmpty ? '「$profileLabel」的' : ''}日期标签已变更为 $displayTag ($dateStr)，是否同步更新定时提醒？"
          : "The date tag has changed to $displayTag ($dateStr)${profileLabel.isNotEmpty ? ' for $profileLabel' : ''}. Would you like to update your scheduled reminder?",
    );

    if (confirmed == true) {
      if (context.mounted) {
        await _ensurePermissions(context);
      }

      await deleteNotification(oldTagLabel, oldTag!.date);
      await upsertNotification(
        ScheduledNotification(
          text: newTagLabel,
          scheduledDate: newTag.date,
          iccid: iccid,
          lastUpdated: DateTime.now(),
        ),
      );
    }
  }

  Future<void> promptAndRemove(
    BuildContext context,
    String iccid,
    DateTag tag, {
    String? profileName,
    String? profileNickname,
    String? regionCode,
  }) async {
    if (!AppSettings().enableScheduledNotifications) return;

    final tagLabel = tag.note ?? tag.raw;
    final existing = await getNotification(tagLabel, tag.date);
    if (existing == null) return;

    if (!context.mounted) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    // Use cleaned nickname (without tags) or fallback to name
    String profileLabel = "";
    if (profileNickname != null && profileNickname.isNotEmpty) {
      final cleanedNickname = ProfileTagUtils.parse(
        profileNickname,
        regionCode: regionCode,
      ).displayName;
      if (cleanedNickname.isNotEmpty) {
        profileLabel = cleanedNickname;
      }
    }
    if (profileLabel.isEmpty && profileName != null && profileName.isNotEmpty) {
      profileLabel = profileName;
    }

    // Display raw tag in quotes if no note
    final displayTag = tag.note ?? '"${tag.raw}"';

    final confirmed = await _showPrompt(
      context,
      isZh ? "移除日程提醒" : "Remove Reminder",
      isZh
          ? "${profileLabel.isNotEmpty ? '「$profileLabel」的' : ''}日期标签 $displayTag 已移除，是否一并取消该定时提醒通知？"
          : "The date tag $displayTag${profileLabel.isNotEmpty ? ' for $profileLabel' : ''} was removed. Would you like to also remove the scheduled notification?",
    );

    if (confirmed == true) {
      await deleteNotification(tagLabel, tag.date);
    }
  }

  Future<void> _ensurePermissions(BuildContext context) async {
    try {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        final result = await Permission.notification.request();
        if (!result.isGranted && context.mounted) {
          final isZh = Localizations.localeOf(
            context,
          ).languageCode.startsWith('zh');
          final tokens = PilotThemeTokens.of(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh
                    ? "未授予系统通知权限，无法发送定时提醒。"
                    : "Refused permissions to schedule notification.",
                style: TextStyle(color: tokens.onPrimary),
              ),
              backgroundColor: tokens.dangerSolid,
              action: SnackBarAction(
                label: isZh ? "前往设置" : "Settings",
                onPressed: () => openAppSettings(),
                textColor: tokens.onPrimary,
              ),
            ),
          );
        }
      }
    } catch (e) {
      // Silently ignore on unsupported platforms (Linux/macOS)
      debugPrint("Permission check not supported or failed: $e");
    }
  }

  Future<bool?> _showPrompt(
    BuildContext context,
    String title,
    String message,
  ) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: isZh ? "关闭" : "Dismiss",
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: title,
          primaryActionLabel: isZh ? "确定" : "Yes",
          secondaryActionLabel: isZh ? "取消" : "No",
          onPrimaryAction: () => Navigator.pop(dialogCtx, true),
          onSecondaryAction: () => Navigator.pop(dialogCtx, false),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              message,
              style: TextStyle(
                fontSize: 14,
                color: tokens.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        );
      },
    );
  }
}
