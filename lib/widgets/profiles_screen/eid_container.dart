// ignore_for_file: unused_field
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../../models/asn1/rsp_definitions.g.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/profile_redaction.dart';
import '../../utils/size_formatter.dart';
import '../common/pilot_visuals.dart';
import '../glass/glass_surface.dart';

class EidContainer extends StatelessWidget {
  static final Logger _log = Logger('EidContainer');
  final String? eid;
  final String? status;
  final ExtendedCardResource? extCardResource;
  final bool showFullEid;
  final VoidCallback onToggleEidVisibility;
  final Function(GlobalKey anchorKey) onContextMenu;

  EidContainer({
    super.key,
    this.eid,
    this.status,
    this.extCardResource,
    required this.showFullEid,
    required this.onToggleEidVisibility,
    required this.onContextMenu,
  });

  final GlobalKey _eidKey = GlobalKey();

  String _maskEid(String? eid) {
    return ProfileRedaction.redactEid(eid, revealFull: showFullEid);
  }

  @override
  Widget build(BuildContext context) {
    if (eid == null && status == null) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final isTinyScreen = MediaQuery.of(context).size.width < 400;
    final isSmallWidth = MediaQuery.of(context).size.width < 300;
    final glass = AppSettings().enableGlassUi || tokens.isGlass;
    final freeBytes = extCardResource?.freeNonVolatileMemory ?? 0;

    final content = Material(
      key: _eidKey,
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onContextMenu(_eidKey),
        onSecondaryTapDown: (details) => onContextMenu(_eidKey),
        onLongPress: () => onContextMenu(_eidKey),
        borderRadius: BorderRadius.circular(tokens.smallRadius + 2),
        child: Ink(
          width: double.infinity,
          height: (isSmallWidth || eid == null) ? 44 : 54,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: glass ? Colors.transparent : tokens.surface,
            borderRadius: BorderRadius.circular(tokens.smallRadius + 2),
            border: glass ? null : Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      mainAxisAlignment: eid == null
                          ? MainAxisAlignment.center
                          : MainAxisAlignment.start,
                      children: [
                        if (eid != null)
                          const EuiccGoldChipIcon(size: 20, active: true)
                        else
                          Icon(
                            Icons.info_outline_rounded,
                            size: 15,
                            color: tokens.danger,
                          ),
                        const SizedBox(width: 8),
                        if (!isTinyScreen && eid != null)
                          Text(
                            'EID ',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.textSecondary,
                            ),
                          ),
                        Flexible(
                          child: Text(
                            eid != null ? _maskEid(eid) : (status ?? ''),
                            style: eid != null
                                ? tokens.tabularStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  )
                                : TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.danger,
                                  ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (eid != null && extCardResource != null) ...[
                const SizedBox(height: 4),
                LayoutBuilder(
                  builder: (context, box) {
                    final showRam = box.maxWidth >= 250;
                    return Row(
                      children: [
                        NvramSegmentedBar(
                          freeBytes: freeBytes,
                          segments: showRam ? 10 : 8,
                          compact: true,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '闪存 ',
                                    style: TextStyle(color: tokens.textSecondary),
                                  ),
                                  TextSpan(
                                    text: SizeFormatter.format(freeBytes),
                                    style: tokens.tabularStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.primary,
                                    ),
                                  ),
                                  if (showRam) ...[
                                    const TextSpan(text: ' · '),
                                    TextSpan(
                                      text: 'RAM ',
                                      style: TextStyle(
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                    TextSpan(
                                      text: SizeFormatter.format(
                                        extCardResource!.freeVolatileMemory ?? 0,
                                      ),
                                      style: tokens.tabularStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.secondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              style: const TextStyle(fontSize: 11),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (glass) {
      return GlassSurface(
        radius: tokens.smallRadius + 2,
        child: content,
      );
    }
    return content;
  }
}
