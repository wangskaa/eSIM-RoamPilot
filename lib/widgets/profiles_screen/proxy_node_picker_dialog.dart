import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/proxy_linkage_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';
import '../common/pilot_visuals.dart';
import '../common/simple_dialog_container.dart';

/// Picker shown from a profile's context menu. Reads the live node list from
/// the Clash external controller and returns either a concrete node name,
/// `''` for "clear the binding / auto match", or `null` when cancelled.
class ProxyNodePickerDialog extends StatefulWidget {
  const ProxyNodePickerDialog({
    super.key,
    required this.profileName,
    required this.iccid,
    required this.currentNode,
    required this.settings,
    this.initialNodes,
  });

  final List<String>? initialNodes;
  final String profileName;
  final String iccid;
  final String? currentNode;
  final AppSettings settings;

  @override
  State<ProxyNodePickerDialog> createState() => _ProxyNodePickerDialogState();
}

class _ProxyNodePickerDialogState extends State<ProxyNodePickerDialog> {
  static const String _auto = '__AUTO__';

  final TextEditingController _manualController = TextEditingController();
  List<String> _nodes = const <String>[];
  bool _loading = true;
  bool _loadFailed = false;
  bool _manual = false;
  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.currentNode ?? _auto;
    _manualController.text = widget.currentNode ?? '';
    final preloaded = widget.initialNodes;
    if (preloaded != null) {
      _nodes = preloaded;
      _loading = false;
    } else {
      unawaited(_loadNodes());
    }
  }

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _loadNodes() async {
    final client = ProxyLinkageService(
      controllerUrl: widget.settings.proxyControllerUrl,
      secret: widget.settings.proxySecret,
    );
    try {
      final group = await client.getGroup(widget.settings.proxyTargetGroup);
      if (group == null || group.all.isEmpty) {
        throw StateError('controller_unavailable');
      }
      if (!mounted) return;
      setState(() {
        _nodes = group.all;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
    } finally {
      client.close();
    }
  }

  bool get _manualMode => _manual || _loadFailed || _nodes.isEmpty;

  String _result() => _manualMode
      ? _manualController.text.trim()
      : (_selected == _auto ? '' : _selected);

  Widget _manualEditor(PilotThemeTokens tokens, String hint) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: PilotLabeledField(
        label: hint,
        child: TextField(
          controller: _manualController,
          decoration: const InputDecoration(
            hintText: '节点名称（留空 = 按国别自动匹配）',
          ),
        ),
      ),
    );
  }

  Widget _nodeTile({
    required PilotThemeTokens tokens,
    required bool selected,
    required String title,
    String? subtitle,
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_off_rounded,
                  size: 18,
                  color: selected ? tokens.cyan : tokens.textTertiary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: selected ? tokens.cyan : tokens.textPrimary,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 1.5),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _nodeList(PilotThemeTokens tokens) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _nodeTile(
          tokens: tokens,
          selected: _selected == _auto,
          title: '自动匹配（按卡国别）',
          subtitle: '不指定固定节点，按 MCC 国别 / 关键词自动推导',
          onTap: () => setState(() {
            _selected = _auto;
            _manual = false;
          }),
        ),
        for (final node in _nodes)
          _nodeTile(
            tokens: tokens,
            selected: _selected == node,
            title: node,
            onTap: () => setState(() {
              _selected = node;
              _manual = false;
            }),
          ),
        TextButton.icon(
          onPressed: () => setState(() => _manual = true),
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('手动输入节点名…'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final suffix = widget.iccid.length > 4
        ? widget.iccid.substring(widget.iccid.length - 4)
        : widget.iccid;

    return SimpleDialogContainer(
      title: '指定代理节点',
      headerAction: PilotIconBox(
        icon: Icons.router_rounded,
        tone: tokens.cyan,
        size: 32,
        iconSize: 16,
      ),
      maxWidth: 440,
      secondaryActionLabel: '取消',
      onSecondaryAction: () => Navigator.pop(context),
      primaryActionLabel: '保存',
      onPrimaryAction: () => Navigator.pop(context, _result()),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.profileName} · ICCID 尾号 $suffix',
              style: tokens.tabularStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '切到这张卡时，自动将策略组【${widget.settings.proxyTargetGroup}】切换至所选节点。',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: _manualMode ? 120 : 280,
              child: _loading
                  ? Center(child: LoadingSpinner(color: tokens.primary))
                  : (_manualMode
                        ? _manualEditor(
                            tokens,
                            _loadFailed
                                ? '控制器未连接或策略组为空，可手动输入节点名：'
                                : '手动输入节点名（留空 = 自动匹配）：',
                          )
                        : _nodeList(tokens)),
            ),
          ],
        ),
      ),
    );
  }
}
