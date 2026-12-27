import 'package:flutter/material.dart';

import '../services/location_mapping_resolver.dart';
import '../services/mock_location_service.dart';
import '../services/remote_gateway_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class LocationConsolePage extends StatefulWidget {
  const LocationConsolePage({super.key, this.embeddedInHub = false});

  final bool embeddedInHub;

  @override
  State<LocationConsolePage> createState() => _LocationConsolePageState();
}

class _LocationConsolePageState extends State<LocationConsolePage> {
  final MockLocationService _mockLocationService = const MockLocationService();
  final AppSettings _settings = AppSettings();

  MockLocationStatus? _status;
  bool _loadingStatus = true;
  bool _injecting = false;

  late String _mode;

  double _selectedLat = 22.3193;
  double _selectedLng = 114.1694;
  String _selectedLabel = '中国香港 · 尖沙咀海旁';

  // true = 常用模板, false = 手动输入
  bool _isTemplateTab = true;

  final TextEditingController _searchController = TextEditingController();
  String _searchKeyword = '';

  final TextEditingController _latController = TextEditingController();
  final TextEditingController _lngController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  bool _saveAsTemplate = false;
  String? _latError;
  String? _lngError;

  @override
  void initState() {
    super.initState();
    _mode = _settings.mockLocationMode;
    final templates = LocationMappingResolver.builtInTemplates;
    if (templates.isNotEmpty) {
      final initial = templates.first;
      _selectedLat = initial.latitude;
      _selectedLng = initial.longitude;
      _selectedLabel = initial.name;
    }
    final remembered = _settings.lastMockLocationRule;
    if (remembered != null) {
      final parts = remembered.split(',');
      final lat = parts.isNotEmpty ? double.tryParse(parts[0].trim()) : null;
      final lng = parts.length > 1 ? double.tryParse(parts[1].trim()) : null;
      if (lat != null && lng != null) {
        _selectedLat = lat;
        _selectedLng = lng;
        _selectedLabel = parts.length > 2
            ? parts.sublist(2).join(',').trim()
            : '自定义地点';
      }
    }
    _latController.text = _selectedLat.toString();
    _lngController.text = _selectedLng.toString();
    _nameController.text = _selectedLabel;

    _loadStatus();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _latController.dispose();
    _lngController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    if (!mounted) return;
    setState(() => _loadingStatus = true);
    try {
      final status = await _mockLocationService.getStatus();
      if (mounted) {
        setState(() {
          _status = status;
          _loadingStatus = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingStatus = false);
      }
    }
  }

  Future<void> _applyInjection() async {
    if (!_isTemplateTab) {
      if (!_validateAndApplyManualInputs()) {
        return;
      }
    }

    setState(() => _injecting = true);
    try {
      final success = await RemoteGatewayService.instance.applyManualLocation(
        latitude: _selectedLat,
        longitude: _selectedLng,
        label: _selectedLabel,
        mode: _mode,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(success ? '注入成功' : '注入失败：请检查上面的权限状态')),
        );
      }
      if (success) {
        await _settings.setLastMockLocationRule(
          '$_selectedLat, $_selectedLng, $_selectedLabel',
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('注入失败：请检查上面的权限状态')));
      }
    } finally {
      if (mounted) {
        setState(() => _injecting = false);
        await _loadStatus();
      }
    }
  }

  Future<void> _stopInjection() async {
    setState(() => _injecting = true);
    try {
      await RemoteGatewayService.instance.stopMockLocation();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已停止注入')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('停止注入失败')));
      }
    } finally {
      if (mounted) {
        setState(() => _injecting = false);
        await _loadStatus();
      }
    }
  }

  bool _validateAndApplyManualInputs() {
    final latText = _latController.text.trim();
    final lngText = _lngController.text.trim();
    final nameText = _nameController.text.trim();

    final lat = double.tryParse(latText);
    final lng = double.tryParse(lngText);

    String? latErr;
    String? lngErr;

    if (lat == null || !lat.isFinite) {
      latErr = '请输入有效纬度 (-90 ~ 90)';
    } else if (lat < -90.0 || lat > 90.0) {
      latErr = '纬度范围必须在 -90 到 90 之间';
    }

    if (lng == null || !lng.isFinite) {
      lngErr = '请输入有效经度 (-180 ~ 180)';
    } else if (lng < -180.0 || lng > 180.0) {
      lngErr = '经度范围必须在 -180 到 180 之间';
    }

    setState(() {
      _latError = latErr;
      _lngError = lngErr;
    });

    if (latErr != null || lngErr != null) {
      return false;
    }

    final finalLat = lat!;
    final finalLng = lng!;
    final finalName = nameText.isEmpty ? '自定义地点' : nameText;

    setState(() {
      _selectedLat = finalLat;
      _selectedLng = finalLng;
      _selectedLabel = finalName;
    });

    if (_saveAsTemplate) {
      final tpl = LocationTemplate(
        id: 'user_${DateTime.now().millisecondsSinceEpoch}',
        name: finalName,
        latitude: finalLat,
        longitude: finalLng,
        countryCode: 'XX',
        isCustom: true,
      );
      _settings.addUserLocationTemplate(tpl);
    }

    return true;
  }

  Widget _panel(PilotThemeTokens tokens, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isMobileShell = MediaQuery.sizeOf(context).width < 840;
    final bottomPad =
        MediaQuery.paddingOf(context).bottom +
        (widget.embeddedInHub && isMobileShell ? 96.0 : 28.0);

    final scrollBody = RefreshIndicator(
      onRefresh: _loadStatus,
      color: tokens.primary,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildStatusCard(tokens),
            const SizedBox(height: 12),
            _buildModeSelector(tokens),
            const SizedBox(height: 12),
            _buildActionButtons(tokens),
            const SizedBox(height: 12),
            _buildLocationSelector(tokens),
            const SizedBox(height: 12),
            _buildLinkageSwitch(tokens),
          ],
        ),
      ),
    );

    if (widget.embeddedInHub) {
      return scrollBody;
    }

    return StyledHeaderScaffold(
      showBackButton: ModalRoute.of(context)?.canPop ?? false,
      title: '虚拟定位',
      subtitle: '不切卡也能单独使用 · 支持系统通道与 Shizuku 注入',
      actions: [
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: tokens.textSecondary),
          tooltip: '刷新状态',
          onPressed: _loadingStatus ? null : _loadStatus,
        ),
      ],
      body: scrollBody,
    );
  }

  Widget _buildStatusCard(PilotThemeTokens tokens) {
    final status = _status;
    final isMocking = status?.isMocking ?? false;
    final isMockApp = status?.isMockApp ?? false;
    final isShizukuAvailable = status?.isShizukuAvailable ?? false;
    final providers = status?.providers ?? const <String>[];

    final coordText = isMocking && status != null
        ? '${status.latitude.toStringAsFixed(5)}, ${status.longitude.toStringAsFixed(5)}'
        : '—';
    final providerText = providers.isEmpty
        ? '无（未注册测试 Provider）'
        : providers.join(' / ');

    final bothUnavailable = !isMockApp && !isShizukuAvailable;

    return _panel(
      tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.my_location_rounded,
                tone: isMocking ? tokens.success : tokens.secondary,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '定位注入状态',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: isMocking
                    ? tokens.semanticPillDecoration(tokens.success, radius: 999)
                    : tokens.neutralPillDecoration(radius: 999),
                child: Text(
                  isMocking ? '● 正在注入' : '待命',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isMocking ? tokens.success : tokens.textSecondary,
                  ),
                ),
              ),
              if (_loadingStatus) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.primary,
                  ),
                ),
              ] else if (widget.embeddedInHub)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 19,
                    color: tokens.textSecondary,
                  ),
                  tooltip: '刷新状态',
                  onPressed: _loadStatus,
                ),
            ],
          ),
          const SizedBox(height: 12),
          _buildStatusRow(
            '注入状态',
            isMocking ? '正在注入' : '未注入',
            tokens,
            valueColor: isMocking ? tokens.success : tokens.textSecondary,
          ),
          const SizedBox(height: 7),
          _buildStatusRow('当前坐标', coordText, tokens, isMono: true),
          const SizedBox(height: 7),
          _buildStatusRow('生效通道', providerText, tokens),
          const SizedBox(height: 7),
          _buildStatusRow(
            '权限',
            '系统模拟位置：${isMockApp ? '已授权' : '未授权'}\nShizuku：${isShizukuAvailable ? '可用' : '不可用'}',
            tokens,
          ),
          if (bothUnavailable) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: tokens.semanticPillDecoration(
                tokens.danger,
                radius: tokens.mediumRadius,
              ),
              child: Text(
                '两种通道都不可用：请到「开发者选项 → 选择模拟位置信息应用」选择本应用，或启动并授权 Shizuku。',
                style: TextStyle(
                  color: tokens.danger,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusRow(
    String label,
    String value,
    PilotThemeTokens tokens, {
    Color? valueColor,
    bool isMono = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: tokens.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: isMono
                ? tokens.tabularStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: valueColor ?? tokens.textPrimary,
                  )
                : TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: valueColor ?? tokens.textPrimary,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildModeSelector(PilotThemeTokens tokens) {
    final modeIdx = _mode == 'shizuku' ? 1 : 0;

    return _panel(
      tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.tune_rounded,
                tone: tokens.violet,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Text(
                '通道选择',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          PilotSegmentedBar(
            selectedIndex: modeIdx,
            onChanged: (idx) {
              final selected = idx == 1 ? 'shizuku' : 'system';
              setState(() => _mode = selected);
              _settings.setMockLocationMode(selected);
            },
            items: [
              PilotSegmentItem(
                label: '系统模拟位置',
                icon: Icons.phone_android_rounded,
                showLiveDot: _status?.isMockApp ?? false,
              ),
              PilotSegmentItem(
                label: 'Shizuku 注入',
                icon: Icons.terminal_rounded,
                accentColor: tokens.violet,
                showLiveDot: _status?.isShizukuAvailable ?? false,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '系统模式需要开发者选项授权；Shizuku 模式通过 shell 注册测试 Provider，二者可同时开启。',
            style: TextStyle(fontSize: 12, color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(PilotThemeTokens tokens) {
    return Row(
      children: [
        Expanded(
          flex: 58,
          child: SizedBox(
            height: 46,
            child: FilledButton.icon(
              onPressed: _injecting ? null : _applyInjection,
              icon: const Icon(Icons.gps_fixed_rounded, size: 18),
              label: Text(_injecting ? '处理中...' : '注入当前坐标'),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 42,
          child: SizedBox(
            height: 46,
            child: OutlinedButton.icon(
              onPressed: _injecting ? null : _stopInjection,
              icon: const Icon(Icons.gps_off_rounded, size: 18),
              label: const Text('停止注入'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLocationSelector(PilotThemeTokens tokens) {
    return _panel(
      tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.explore_rounded,
                tone: tokens.secondary,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Text(
                '地点选择',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          PilotSegmentedBar(
            selectedIndex: _isTemplateTab ? 0 : 1,
            onChanged: (idx) => setState(() => _isTemplateTab = idx == 0),
            items: [
              PilotSegmentItem(
                label: '常用模板',
                icon: Icons.public_rounded,
                accentColor: tokens.secondary,
              ),
              PilotSegmentItem(
                label: '手动输入',
                icon: Icons.pin_drop_rounded,
                accentColor: tokens.cyan,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_isTemplateTab)
            _buildTemplateListSection(tokens)
          else
            _buildManualInputSection(tokens),
        ],
      ),
    );
  }

  Widget _buildTemplateListSection(PilotThemeTokens tokens) {
    final allTemplates = _settings.allLocationTemplates;
    final query = _searchKeyword.trim().toLowerCase();

    final filtered = allTemplates.where((tpl) {
      if (query.isEmpty) return true;
      return tpl.name.toLowerCase().contains(query) ||
          tpl.countryCode.toLowerCase().contains(query) ||
          tpl.latitude.toString().contains(query) ||
          tpl.longitude.toString().contains(query);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 40,
          child: TextField(
            controller: _searchController,
            textAlignVertical: TextAlignVertical.center,
            decoration: InputDecoration(
              hintText: '搜索地名、国家或经纬度…',
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: tokens.textSecondary,
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 40,
              ),
              suffixIcon: _searchKeyword.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 17),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchKeyword = '');
                      },
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onChanged: (val) => setState(() => _searchKeyword = val),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 272,
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    '无匹配模板',
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                )
              : ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final tpl = filtered[index];
                    final isSelected =
                        (_selectedLat - tpl.latitude).abs() < 0.00001 &&
                        (_selectedLng - tpl.longitude).abs() < 0.00001;

                    return Material(
                      color: isSelected
                          ? tokens.surfaceActive
                          : tokens.cockpitSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? tokens.borderActive
                              : tokens.borderSubtle,
                          width: isSelected ? 1.4 : 1.0,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        onTap: () {
                          setState(() {
                            _selectedLat = tpl.latitude;
                            _selectedLng = tpl.longitude;
                            _selectedLabel = tpl.name;
                            _latController.text = tpl.latitude.toString();
                            _lngController.text = tpl.longitude.toString();
                            _nameController.text = tpl.name;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              IsoCountryBadge(isoCode: tpl.countryCode),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tpl.name,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${tpl.latitude}, ${tpl.longitude}',
                                      style: tokens.tabularStyle(
                                        fontSize: 11.5,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 18,
                                  color: tokens.primary,
                                ),
                              if (tpl.isCustom)
                                IconButton(
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: tokens.danger,
                                  ),
                                  tooltip: '删除自定义模板',
                                  onPressed: () async {
                                    await _settings.deleteUserLocationTemplate(
                                      tpl.id,
                                    );
                                    if (!mounted) return;
                                    setState(() {});
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 50% : 50% business-proportional Latitude & Longitude grid.
  /// Preserves `_latController` as `TextField.at(0)` and `_lngController` as
  /// `TextField.at(1)` for test compatibility.
  Widget _buildManualInputSection(PilotThemeTokens tokens) {
    final latField = PilotLabeledField(
      label: '纬度 (-90 ~ 90)',
      child: TextField(
        controller: _latController,
        style: tokens.tabularStyle(fontSize: 13.5),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: InputDecoration(
          hintText: '22.3193',
          errorText: _latError,
        ),
        onChanged: (_) {
          if (_latError != null) {
            setState(() => _latError = null);
          }
        },
      ),
    );

    final lngField = PilotLabeledField(
      label: '经度 (-180 ~ 180)',
      child: TextField(
        controller: _lngController,
        style: tokens.tabularStyle(fontSize: 13.5),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: InputDecoration(
          hintText: '114.1694',
          errorText: _lngError,
        ),
        onChanged: (_) {
          if (_lngError != null) {
            setState(() => _lngError = null);
          }
        },
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackVertically = constraints.maxWidth < 310;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
              label: '地点名称',
              child: TextField(
                controller: _nameController,
                decoration: const InputDecoration(hintText: '自定义地点'),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '保存为常用模板',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                PilotSwitch(
                  value: _saveAsTemplate,
                  semanticLabel: '保存为常用模板',
                  onChanged: (val) => setState(() => _saveAsTemplate = val),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildLinkageSwitch(PilotThemeTokens tokens) {
    return _panel(
      tokens,
      child: Row(
        children: [
          PilotIconBox(
            icon: Icons.bolt_rounded,
            tone: tokens.gold,
            size: 34,
            iconSize: 17,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '切卡时自动注入对应国家定位',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '关闭时本页仍可手动注入；开启后切卡会自动按卡国别注入。',
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          PilotSwitch(
            value: _settings.mockLocationLinkageEnabled,
            onChanged: (val) async {
              await _settings.setMockLocationLinkageEnabled(val);
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }
}
