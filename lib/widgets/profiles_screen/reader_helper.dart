import 'package:flutter/material.dart';
import '../../adapter/ble/ble_adapter.dart';
import '../../theme/app_theme.dart';

class ReaderHelper {
  static IconData getBleAdapterIconData(BleAdapterType type) => switch (type) {
    BleAdapterType.redBle => Icons.sim_card_rounded,
    BleAdapterType.redBle2 => Icons.developer_board_rounded,
    BleAdapterType.glocalMe => Icons.public_rounded,
    BleAdapterType.nineEsim => Icons.filter_9_rounded,
    BleAdapterType.beeSim => Icons.hive_rounded,
    BleAdapterType.simLink => Icons.link_rounded,
    _ => BleAdapterType.kindOf(type)?.icon ?? Icons.bluetooth_rounded,
  };

  static Color getBleAdapterTone(BleAdapterType type, PilotThemeTokens tokens) =>
      switch (type) {
        BleAdapterType.beeSim => tokens.gold,
        BleAdapterType.simLink => tokens.warning,
        BleAdapterType.nineEsim => tokens.secondary,
        BleAdapterType.glocalMe => tokens.cyan,
        BleAdapterType.redBle2 => tokens.violet,
        BleAdapterType.redBle => tokens.primary,
        _ => tokens.cyan,
      };

  static IconData getIconData(String? reader) {
    if (reader == null) return Icons.devices_other_rounded;

    final bleType = BleAdapterType.fromReaderId(reader);
    if (bleType != null) return getBleAdapterIconData(bleType);

    if (reader.startsWith('omapi:')) {
      return Icons.sim_card_rounded;
    }

    if (reader.startsWith('tmapi:') || reader.contains('|telephony:')) {
      return Icons.smartphone_rounded;
    }

    if (reader.startsWith('remocard:')) {
      return Icons.cloud_rounded;
    }

    if (reader.startsWith('qrtr:') || reader.startsWith('hal:')) {
      return Icons.memory_rounded;
    }

    return Icons.usb_rounded;
  }

  static Color? getIconColor(
    String? reader,
    BuildContext context, {
    Color? overrideColor,
  }) {
    if (overrideColor != null) return overrideColor;

    final tokens = PilotThemeTokens.of(context);
    if (reader == null) return tokens.textSecondary;

    final bleType = BleAdapterType.fromReaderId(reader);
    if (bleType != null) {
      return getBleAdapterTone(bleType, tokens);
    }

    if (reader.startsWith('omapi:')) {
      return tokens.secondary;
    }

    if (reader.startsWith('tmapi:') || reader.contains('|telephony:')) {
      return tokens.gold;
    }

    if (reader.startsWith('remocard:')) {
      return tokens.cyan;
    }

    if (reader.startsWith('qrtr:') || reader.startsWith('hal:')) {
      return tokens.violet;
    }

    return tokens.primary;
  }

  static bool isPersistent(String? readerId) {
    if (readerId == null) return false;
    return readerId.startsWith('remocard:') ||
        BleAdapterType.fromReaderId(readerId) != null;
  }
}
