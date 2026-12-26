import 'package:flutter/material.dart';

import '../models/profile_card_bottom_data.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/size_formatter.dart';

/// Carrier telemetry strip (phone number, line expiry, balance, and data quota
/// progress bars) rendered inside `ProfileCard` using WCAG-clamped dynamic
/// accents (`>= 4.8:1` contrast) and `11sp` tabular monospace numerals.
class ProfileCardBottom extends StatelessWidget {
  final Color themeColor;
  final String? phoneNumber;
  final String? lineExpiry;
  final String? balance;
  final List<ProfilePackage> packages;
  final bool inHeroCard;

  const ProfileCardBottom({
    super.key,
    required this.themeColor,
    this.phoneNumber,
    this.lineExpiry,
    this.balance,
    this.packages = const [],
    this.inHeroCard = false,
  });

  @override
  Widget build(BuildContext context) {
    if (phoneNumber == null && balance == null && packages.isEmpty) {
      return const SizedBox.shrink();
    }

    final tokens = PilotThemeTokens.of(context);
    final accent = tokens.clampReadableAccent(themeColor);

    return Container(
      decoration: BoxDecoration(
        color: inHeroCard
            ? tokens.surfaceElevated.withValues(alpha: tokens.isDark ? 0.42 : 0.65)
            : tokens.surfaceSubtle,
        border: Border(
          top: BorderSide(color: tokens.borderSubtle, width: 1),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (phoneNumber != null || balance != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (phoneNumber != null)
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.phone_android_rounded,
                          size: 13,
                          color: tokens.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            phoneNumber!,
                            style: tokens.tabularStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (lineExpiry != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            '有效期 ${_formatDate(lineExpiry!)}',
                            style: tokens.tabularStyle(
                              fontSize: 11,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (balance != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(
                          alpha: tokens.isDark ? 0.16 : 0.10,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: accent.withValues(
                            alpha: tokens.isDark ? 0.34 : 0.24,
                          ),
                        ),
                      ),
                      child: Text(
                        balance!,
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (packages.isNotEmpty) ...[
            if (phoneNumber != null || balance != null)
              const SizedBox(height: 7),
            for (var i = 0; i < packages.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _buildPackageRow(tokens, accent, packages[i]),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildPackageRow(
    PilotThemeTokens tokens,
    Color accent,
    ProfilePackage pkg,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                pkg.name,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${SizeFormatter.format(pkg.remainingBytes.toInt())} / ${SizeFormatter.format(pkg.totalBytes.toInt())}',
              style: tokens.tabularStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ],
        ),
        if (pkg.expiry != null) ...[
          const SizedBox(height: 1.5),
          Text(
            '到期 ${_formatDate(pkg.expiry!)}',
            style: tokens.tabularStyle(
              fontSize: 11,
              color: tokens.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: pkg.progress.clamp(0.0, 1.0),
            backgroundColor: tokens.border.withValues(alpha: 0.55),
            color: accent,
            minHeight: 3.5,
          ),
        ),
      ],
    );
  }

  String _formatDate(String dateStr) {
    try {
      final dt = DateTime.parse(dateStr);
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    } catch (_) {
      return dateStr.split('T').first.split(' ').first;
    }
  }
}
