import 'package:flutter/material.dart';

import '../adapter/euicc_adapter.dart';
import '../l10n/app_localizations.dart';
import '../logic/profile_manager.dart';
import '../models/euicc_profile.dart';
import '../services/profile_metadata_service.dart';
import '../services/tag_notification_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/profile_tag_utils.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';

class ProfileTagManagerPage extends StatefulWidget {
  final EuiccProfile profile;
  final ProfileManager manager;
  final Reader reader;

  const ProfileTagManagerPage({
    super.key,
    required this.profile,
    required this.manager,
    required this.reader,
  });

  @override
  State<ProfileTagManagerPage> createState() => _ProfileTagManagerPageState();
}

class _ProfileTagManagerPageState extends State<ProfileTagManagerPage> {
  late List<ProfileTag> _tags;
  bool _isLoading = false;
  final TextEditingController _textTagController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final parsed = ProfileTagUtils.parse(widget.profile.nickname);
    _tags = List.from(parsed.tags);
  }

  @override
  void dispose() {
    _textTagController.dispose();
    super.dispose();
  }

  Future<void> _saveTags() async {
    setState(() => _isLoading = true);
    try {
      final parsed = ProfileTagUtils.parse(widget.profile.nickname);
      final oldDateTag = parsed.tags.whereType<DateTag>().firstOrNull;
      final newDateTag = _tags.whereType<DateTag>().firstOrNull;

      final fullNickname = ProfileTagUtils.format(parsed.name, _tags);

      await widget.manager.adapter.runExclusive(() async {
        await widget.manager.adapter.connect(widget.reader);
        final channel = await widget.manager.openSession();
        try {
          await widget.manager.renameProfile(
            widget.profile.iccid,
            fullNickname,
            useChannel: channel,
          );
        } finally {
          await channel.close();
        }
      });

      if (mounted) {
        if (newDateTag != null) {
          if (oldDateTag == null) {
            await TagNotificationService().promptAndSchedule(
              context,
              widget.profile.iccid,
              newDateTag,
            );
          } else if (oldDateTag.raw != newDateTag.raw) {
            await TagNotificationService().promptAndReschedule(
              context,
              widget.profile.iccid,
              oldDateTag,
              newDateTag,
            );
          }
        } else if (oldDateTag != null) {
          await TagNotificationService().promptAndRemove(
            context,
            widget.profile.iccid,
            oldDateTag,
          );
        }
      }

      final metaService = await ProfileMetadataService.getInstance();
      await metaService.saveProfile(
        iccid: widget.profile.iccid,
        nickname: fullNickname,
        tags: _tags.map((t) => t.raw).toList(),
      );

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        final tokens = PilotThemeTokens.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${AppLocalizations.of(context)!.failedToSaveTags}: $e',
            ),
            backgroundColor: tokens.dangerSolid,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _addTextTag() {
    final text = _textTagController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _tags.add(TextTag(text));
      _textTagController.clear();
    });
  }

  Future<void> _pickDateTag([DateTag? existingTag]) async {
    final DateTime initialDate =
        existingTag?.date ?? DateTime.now().add(const Duration(days: 30));
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );

    if (picked != null && mounted) {
      final l10n = AppLocalizations.of(context)!;
      final tokens = PilotThemeTokens.of(context);
      final noteController = TextEditingController(
        text: existingTag?.note ?? '',
      );
      Animation<double>? routeAnim;
      final String? note;
      try {
        note = await showGeneralDialog<String>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.note,
          barrierColor: tokens.scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (dialogCtx, anim1, anim2) {
            routeAnim = anim1;
            return SimpleDialogContainer(
              title: l10n.addNoteOptional,
              secondaryActionLabel: l10n.cancel,
              onSecondaryAction: () => Navigator.pop(dialogCtx),
              primaryActionLabel: l10n.add,
              onPrimaryAction: () =>
                  Navigator.pop(dialogCtx, noteController.text.trim()),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: PilotLabeledField(
                  label: l10n.note,
                  child: SizedBox(
                    height: 44,
                    child: TextField(
                      controller: noteController,
                      autofocus: true,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.noteHint,
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: tokens.textTertiary,
                        ),
                        filled: true,
                        fillColor: tokens.cockpitSurface,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          borderSide: BorderSide(color: tokens.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          borderSide: BorderSide(
                            color: tokens.borderActive,
                            width: 1.4,
                          ),
                        ),
                      ),
                      onSubmitted: (val) =>
                          Navigator.pop(dialogCtx, val.trim()),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      } finally {
        disposeControllersAfterModal(routeAnim, [noteController]);
      }

      final resolvedNote = note;
      if (resolvedNote != null && mounted) {
        setState(() {
          _tags.removeWhere((t) => t is DateTag);
          _tags.add(
            DateTag(picked, resolvedNote.isEmpty ? null : resolvedNote),
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.manageTags,
      subtitle: widget.profile.displayName,
      actions: [
        if (_isLoading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: LoadingSpinner(
              size: 18,
              strokeWidth: 2,
              color: tokens.primary,
            ),
          )
        else
          IconButton(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(Icons.check_rounded, color: tokens.primary, size: 22),
            onPressed: _saveTags,
            tooltip: l10n.save,
          ),
      ],
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(tokens, l10n.activeTags),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: _tags.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: Text(
                          l10n.noTagsAssigned,
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _tags
                          .map((tag) => _buildTagChip(tokens, tag))
                          .toList(),
                    ),
            ),
            const SizedBox(height: 20),
            _buildSectionHeader(tokens, l10n.addNewTag),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PilotLabeledField(
                    label: l10n.textTagHint,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final stack =
                            box.maxWidth < 310 ||
                            MediaQuery.textScalerOf(context).scale(1.0) > 1.22;
                        final field = SizedBox(
                          height: 44,
                          child: TextField(
                            controller: _textTagController,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: tokens.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: l10n.textTagHint,
                              hintStyle: TextStyle(
                                fontSize: 13,
                                color: tokens.textTertiary,
                              ),
                              filled: true,
                              fillColor: tokens.cockpitSurface,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                                borderSide: BorderSide(color: tokens.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                                borderSide: BorderSide(
                                  color: tokens.borderActive,
                                  width: 1.4,
                                ),
                              ),
                            ),
                            onSubmitted: (_) => _addTextTag(),
                          ),
                        );
                        final addBtn = SizedBox(
                          width: stack ? double.infinity : null,
                          height: 44,
                          child: FilledButton.tonalIcon(
                            onPressed: _addTextTag,
                            style: FilledButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(
                              l10n.add,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        );
                        if (stack) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              field,
                              const SizedBox(height: 10),
                              addBtn,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: field),
                            const SizedBox(width: 10),
                            addBtn,
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton.icon(
                      onPressed: _pickDateTag,
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.primarySolid,
                        foregroundColor: tokens.switchThumbOn,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius + 1,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.calendar_today_outlined, size: 17),
                      label: Text(
                        l10n.addDateExpiryTag,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(PilotThemeTokens tokens, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.0,
          color: tokens.textSecondary,
        ),
      ),
    );
  }

  Widget _buildTagChip(PilotThemeTokens tokens, ProfileTag tag) {
    final isDate = tag is DateTag;
    final isUrgentDate =
        isDate && (tag.countdown.isNegative || tag.countdown.inDays <= 7);
    final color = isDate
        ? (tag.countdown.isNegative
              ? tokens.danger
              : (tag.countdown.inDays <= 7
                    ? tokens.gold
                    : tokens.textSecondary))
        : tokens.accentForKey((tag as TextTag).text);

    return InputChip(
      avatar: Icon(
        isDate ? Icons.event_rounded : Icons.label_rounded,
        size: 15,
        color: color,
      ),
      label: Text(
        isDate
            ? '${tag.displayDate}${tag.note != null ? ' (${tag.note})' : ''}'
            : (tag as TextTag).text,
        style: isDate
            ? tokens.tabularStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              )
            : TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
      ),
      onPressed: () {
        if (isDate) {
          _pickDateTag(tag);
        } else {
          setState(() {
            _textTagController.text = (tag as TextTag).text;
            _tags.remove(tag);
          });
        }
      },
      onDeleted: () {
        setState(() {
          _tags.remove(tag);
        });
      },
      deleteIcon: Icon(Icons.close_rounded, size: 15, color: color),
      backgroundColor: isDate && !isUrgentDate
          ? tokens.cockpitSurface
          : color.withValues(alpha: tokens.isDark ? 0.16 : 0.09),
      side: BorderSide(
        color: isDate && !isUrgentDate
            ? tokens.border
            : color.withValues(alpha: 0.42),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
      ),
    );
  }
}
