import 'package:flutter/material.dart';

import '../../services/location_mapping_resolver.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/pilot_visuals.dart';

/// Picker dialog for binding an eSIM profile to a specific virtual location
/// template or custom latitude/longitude coordinates.
class LocationPickerDialog extends StatefulWidget {
  const LocationPickerDialog({
    super.key,
    required this.profileName,
    required this.iccid,
    required this.currentLocationRule,
    required this.settings,
    this.initialTemplates,
  });

  final String profileName;
  final String iccid;
  final String? currentLocationRule;
  final AppSettings settings;
  final List<LocationTemplate>? initialTemplates;

  @override
  State<LocationPickerDialog> createState() => _LocationPickerDialogState();
}

class _LocationPickerDialogState extends State<LocationPickerDialog> {
  static const String _autoKey = '__AUTO__';

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _latController = TextEditingController();
  final TextEditingController _lngController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  bool _isManualMode = false;
  bool _saveAsTemplate = false;
  String _selectedTemplateId = _autoKey;
  String? _manualError;

  late List<LocationTemplate> _templates;

  @override
  void initState() {
    super.initState();
    _templates =
        widget.initialTemplates ?? widget.settings.allLocationTemplates;

    final current = widget.currentLocationRule?.trim();
    if (current != null && current.isNotEmpty) {
      final matched = _templates.firstWhere(
        (t) =>
            current.startsWith('${t.latitude}, ${t.longitude}') ||
            current == t.formattedValue,
        orElse: () => const LocationTemplate(
          id: '__CUSTOM_MATCH__',
          name: '',
          latitude: 0,
          longitude: 0,
          countryCode: '',
        ),
      );

      if (matched.id != '__CUSTOM_MATCH__') {
        _selectedTemplateId = matched.id;
      } else {
        _isManualMode = true;
        final parts = current.split(',');
        if (parts.isNotEmpty) _latController.text = parts[0].trim();
        if (parts.length > 1) _lngController.text = parts[1].trim();
        if (parts.length > 2) {
          _nameController.text = parts.sublist(2).join(',').trim();
        }
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _latController.dispose();
    _lngController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  List<LocationTemplate> get _filteredTemplates {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _templates;
    return _templates.where((t) {
      return t.name.toLowerCase().contains(query) ||
          t.countryCode.toLowerCase().contains(query) ||
          t.latitude.toString().contains(query) ||
          t.longitude.toString().contains(query);
    }).toList();
  }

  void _validateAndSubmitManual() {
    final latStr = _latController.text.trim();
    final lngStr = _lngController.text.trim();
    final name = _nameController.text.trim().isEmpty
        ? '自定义地点'
        : _nameController.text.trim();

    final lat = double.tryParse(latStr);
    final lng = double.tryParse(lngStr);

    if (lat == null || !lat.isFinite || lat < -90.0 || lat > 90.0) {
      setState(() => _manualError = '纬度必须为 -90.0 到 90.0 之间的数值');
      return;
    }
    if (lng == null || !lng.isFinite || lng < -180.0 || lng > 180.0) {
      setState(() => _manualError = '经度必须为 -180.0 到 180.0 之间的数值');
      return;
    }

    if (_saveAsTemplate) {
      final newTpl = LocationTemplate(
        id: 'user_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        latitude: lat,
        longitude: lng,
        countryCode: 'XX',
        isCustom: true,
      );
      widget.settings.addUserLocationTemplate(newTpl);
    }

    Navigator.of(context).pop('$lat, $lng, $name');
  }

  void _submitSelection() {
    if (_isManualMode) {
      _validateAndSubmitManual();
      return;
    }
    if (_selectedTemplateId == _autoKey) {
      Navigator.of(context).pop('');
      return;
    }
    final tpl = _templates.firstWhere((t) => t.id == _selectedTemplateId);
    Navigator.of(context).pop(tpl.formattedValue);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 640),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: tokens.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: tokens.isDark ? 0.48 : 0.14,
                ),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              Row(
                children: [
                  PilotIconBox(
                    icon: Icons.location_on_rounded,
                    tone: tokens.secondary,
                    size: 38,
                    iconSize: 19,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '指定虚拟定位 · ${widget.profileName}',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'ICCID: ${widget.iccid}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.tabularStyle(
                            fontSize: 11,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.currentLocationRule != null &&
                      widget.currentLocationRule!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      onTap: () => Navigator.of(context).pop(''),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          tokens.danger,
                          radius: tokens.smallRadius,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.close_rounded,
                              size: 13.5,
                              color: tokens.danger,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '清除指定',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.danger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              PilotSegmentedBar(
                compact: true,
                selectedIndex: _isManualMode ? 1 : 0,
                onChanged: (idx) {
                  setState(() {
                    _isManualMode = idx == 1;
                    _manualError = null;
                  });
                },
                items: [
                  PilotSegmentItem(
                    label: '常用定位模板',
                    icon: Icons.bookmarks_rounded,
                    accentColor: tokens.secondary,
                  ),
                  PilotSegmentItem(
                    label: '手动输入经纬度',
                    icon: Icons.edit_location_alt_rounded,
                    accentColor: tokens.cyan,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _isManualMode
                    ? _buildManualForm(tokens)
                    : _buildTemplateList(tokens),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    flex: 44,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(null),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 56,
                    child: FilledButton(
                      onPressed: _submitSelection,
                      child: const Text('确定绑定'),
                    ),
                  ),
                ],
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTemplateList(PilotThemeTokens tokens) {
    final filtered = _filteredTemplates;

    Widget buildRadioCard({
      required bool selected,
      required Widget leading,
      required String title,
      required String subtitle,
      bool isMonoSubtitle = false,
      Widget? trailing,
      required VoidCallback onTap,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: selected ? tokens.surfaceActive : tokens.cockpitSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            side: BorderSide(
              color: selected ? tokens.borderActive : tokens.borderSubtle,
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_off_rounded,
                    size: 18,
                    color: selected ? tokens.secondary : tokens.textTertiary,
                  ),
                  const SizedBox(width: 8),
                  leading,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: selected
                                ? tokens.secondary
                                : tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          subtitle,
                          style: isMonoSubtitle
                              ? tokens.tabularStyle(
                                  fontSize: 11,
                                  color: tokens.textSecondary,
                                )
                              : TextStyle(
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                        ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        SizedBox(
          height: 38,
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '搜索地名、国家或经纬度…',
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: tokens.textSecondary,
              ),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              buildRadioCard(
                selected: _selectedTemplateId == _autoKey,
                leading: Icon(
                  Icons.public_rounded,
                  size: 18,
                  color: tokens.primary,
                ),
                title: '自动根据卡国别匹配',
                subtitle: '切卡时根据卡片别名/MCC 自动推导该国代表城市坐标',
                onTap: () => setState(() => _selectedTemplateId = _autoKey),
              ),
              for (final tpl in filtered)
                buildRadioCard(
                  selected: _selectedTemplateId == tpl.id,
                  leading: IsoCountryBadge(
                    isoCode: tpl.countryCode,
                    compact: true,
                  ),
                  title: tpl.name,
                  subtitle:
                      '${tpl.latitude.toStringAsFixed(4)}, ${tpl.longitude.toStringAsFixed(4)}',
                  isMonoSubtitle: true,
                  trailing: tpl.isCustom
                      ? IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: tokens.danger,
                          ),
                          tooltip: '删除自定义模板',
                          onPressed: () async {
                            await widget.settings.deleteUserLocationTemplate(
                              tpl.id,
                            );
                            if (!mounted) return;
                            setState(() {
                              _templates = widget.settings.allLocationTemplates;
                              if (_selectedTemplateId == tpl.id) {
                                _selectedTemplateId = _autoKey;
                              }
                            });
                          },
                        )
                      : null,
                  onTap: () => setState(() => _selectedTemplateId = tpl.id),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildManualForm(PilotThemeTokens tokens) {
    final latField = PilotLabeledField(
      label: '纬度 (Latitude)',
      child: TextField(
        controller: _latController,
        style: tokens.tabularStyle(fontSize: 13.5),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: const InputDecoration(
          hintText: '22.3193 (-90~90)',
        ),
      ),
    );

    final lngField = PilotLabeledField(
      label: '经度 (Longitude)',
      child: TextField(
        controller: _lngController,
        style: tokens.tabularStyle(fontSize: 13.5),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: const InputDecoration(
          hintText: '114.1694 (-180~180)',
        ),
      ),
    );

    return SingleChildScrollView(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackVertically = constraints.maxWidth < 300;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '直接输入任意经纬度，切卡时将直接注入该坐标：',
                style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
              ),
              const SizedBox(height: 12),
              if (stackVertically) ...[
                latField,
                const SizedBox(height: 10),
                lngField,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: latField),
                    const SizedBox(width: 10),
                    Expanded(child: lngField),
                  ],
                ),
              const SizedBox(height: 12),
              PilotLabeledField(
                label: '地点/备注名称',
                child: TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    hintText: '例: 香港尖沙咀天星码头',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '保存为常用模板（其他卡片可直接选用）',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    PilotSwitch(
                      value: _saveAsTemplate,
                      semanticLabel: '保存为常用模板',
                      onChanged: (v) => setState(() => _saveAsTemplate = v),
                    ),
                  ],
                ),
              ),
              if (_manualError != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: tokens.semanticPillDecoration(
                    tokens.danger,
                    radius: 8,
                  ),
                  child: Text(
                    _manualError!,
                    style: TextStyle(
                      color: tokens.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
