import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/profile_metadata_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/iccid_formatter.dart';
import '../utils/profile_tag_utils.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class TagManagerPage extends StatefulWidget {
  const TagManagerPage({super.key});

  @override
  State<TagManagerPage> createState() => _TagManagerPageState();
}

class _TagManagerPageState extends State<TagManagerPage> {
  bool _isLoading = true;
  Map<String, List<ProfileMetadata>> _tagsToProfiles = {};
  List<String> _sortedTags = [];
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final service = await ProfileMetadataService.getInstance();
      final profiles = await service.getAllProfiles();

      final Map<String, List<ProfileMetadata>> map = {};
      for (final profile in profiles) {
        for (final tagStr in profile.tags) {
          try {
            map.putIfAbsent(tagStr, () => []).add(profile);
          } catch (_) {}
        }
      }

      final sortedTags = map.keys.toList()..sort();

      if (!mounted) return;
      setState(() {
        _tagsToProfiles = map;
        _sortedTags = sortedTags;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isZh ? '加载标签失败：$e' : 'Failed to load tags: $e',
            ),
          ),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  List<String> get _filteredTags {
    if (_searchQuery.isEmpty) return _sortedTags;
    final query = _searchQuery.toLowerCase();
    return _sortedTags.where((tagStr) {
      if (tagStr.toLowerCase().contains(query)) return true;
      final profiles = _tagsToProfiles[tagStr] ?? [];
      return profiles.any(
        (p) =>
            p.displayName.toLowerCase().contains(query) ||
            p.iccid.toLowerCase().contains(query),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final filtered = _filteredTags;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.tagManager,
      subtitle: l10n.activeTagsCount(_sortedTags.length),
      body: _isLoading
          ? Center(child: LoadingSpinner(color: tokens.primary))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: SizedBox(
                    height: 42,
                    child: TextField(
                      controller: _searchController,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.searchTagsOrProfiles,
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: tokens.textTertiary,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: tokens.textSecondary,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                tooltip: l10n.clear,
                                icon: Icon(
                                  Icons.clear_rounded,
                                  size: 17,
                                  color: tokens.textSecondary,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: tokens.surface,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          borderSide: BorderSide(color: tokens.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          borderSide: BorderSide(
                            color: tokens.borderActive,
                            width: 1.4,
                          ),
                        ),
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v),
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? _buildEmptyState(tokens, l10n)
                      : ListView.builder(
                          padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final tagStr = filtered[index];
                            final profiles = _tagsToProfiles[tagStr] ?? [];
                            final tag = ProfileTag.parse(tagStr);
                            return _buildTagExpansionTile(
                              tokens,
                              l10n,
                              tag,
                              profiles,
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildEmptyState(PilotThemeTokens tokens, AppLocalizations l10n) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PilotIconBox(
                icon: Icons.label_off_outlined,
                tone: tokens.textTertiary,
                size: 52,
                iconSize: 24,
              ),
              const SizedBox(height: 14),
              Text(
                l10n.noTagsFound,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.addTagsFromProfileMenu,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTagExpansionTile(
    PilotThemeTokens tokens,
    AppLocalizations l10n,
    ProfileTag tag,
    List<ProfileMetadata> profiles,
  ) {
    final isDate = tag is DateTag;
    final color = isDate
        ? (tag.countdown.isNegative
              ? tokens.danger
              : (tag.countdown.inDays <= 7
                    ? tokens.gold
                    : tokens.secondary))
        : tokens.accentForKey((tag as TextTag).text);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Material(
          type: MaterialType.transparency,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 4,
              ),
              iconColor: tokens.textSecondary,
              collapsedIconColor: tokens.textSecondary,
              leading: PilotIconBox(
                icon: isDate
                    ? Icons.calendar_today_rounded
                    : Icons.label_rounded,
                tone: color,
                size: 36,
                iconSize: 18,
              ),
              title: Text(
                isDate ? tag.displayDate : (tag as TextTag).text,
                style: isDate
                    ? tokens.tabularStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      )
                    : TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
              ),
              subtitle: Text(
                l10n.profileCount(profiles.length),
                style: tokens.tabularStyle(
                  fontSize: 12,
                  color: tokens.textSecondary,
                ),
              ),
              trailing: isDate
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3.5,
                      ),
                      decoration: tokens.semanticPillDecoration(
                        color,
                        radius: 6,
                      ),
                      child: Text(
                        _formatCountdown(context, tag.countdown),
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: tokens.semanticPillDecoration(
                        color,
                        radius: 6,
                      ),
                      child: Text(
                        '${profiles.length}',
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    ),
              children: [
                Divider(height: 1, color: tokens.borderSubtle),
                for (var i = 0; i < profiles.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, indent: 60, color: tokens.borderSubtle),
                  _buildProfileRow(tokens, l10n, profiles[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileRow(
    PilotThemeTokens tokens,
    AppLocalizations l10n,
    ProfileMetadata p,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          IsoCountryBadge(
            isoCode: p.flag,
            mcc: p.mcc,
            mnc: p.mnc,
            iccid: p.iccid,
            compact: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ProfileTagUtils.parse(
                    p.nickname,
                    regionCode: p.flag,
                  ).displayName,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${l10n.iccid}: ${IccidFormatter.forDisplay(p.iccid)}',
                  style: tokens.monoStyle(
                    fontSize: 11,
                    color: tokens.textSecondary,
                  ),
                ),
                if (p.eid != null)
                  Text(
                    'EID: ${p.eid}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      fontSize: 10.5,
                      color: tokens.textTertiary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatCountdown(BuildContext context, Duration d) {
    final l10n = AppLocalizations.of(context)!;
    if (d.isNegative) return l10n.expired;
    if (d.inDays > 0) return l10n.daysLeft(d.inDays);
    if (d.inHours > 0) return l10n.hoursLeft(d.inHours);
    return l10n.expiresSoon;
  }
}
