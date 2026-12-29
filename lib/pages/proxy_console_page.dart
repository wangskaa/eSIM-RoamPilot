import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../services/proxy_linkage_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/swallowed_error.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class ProxyConsolePage extends StatefulWidget {
  const ProxyConsolePage({super.key, this.embeddedInHub = false});

  final bool embeddedInHub;

  @override
  State<ProxyConsolePage> createState() => _ProxyConsolePageState();
}

class _ProxyConsolePageState extends State<ProxyConsolePage> {
  static final Logger _log = Logger('ProxyConsolePage');
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _secretController = TextEditingController();
  final TextEditingController _groupController = TextEditingController();

  late final ProxyLinkageService _service;
  Timer? _delayFlushTimer;

  bool _testingConnection = false;
  bool _savingConfig = false;
  bool _refreshingAll = false;
  bool _measuringAll = false;
  final Set<String> _measuringNodes = <String>{};
  final Map<String, int?> _localDelays = <String, int?>{};

  String? _connectionStatus;
  bool _connectionSuccess = false;

  bool _controllerUnreachable = false;
  List<ProxyGroupInfo> _groups = const <ProxyGroupInfo>[];
  List<ProxyNodeInfo> _nodes = const <ProxyNodeInfo>[];
  String? _selectedGroup;
  String? _currentNode;

  bool _linkageEnabled = false;
  bool _autoRestore = true;

  @override
  void initState() {
    super.initState();
    final settings = AppSettings();
    _urlController.text = settings.proxyControllerUrl;
    _secretController.text = settings.proxySecret ?? '';
    _groupController.text = settings.proxyTargetGroup;
    _selectedGroup = settings.proxyTargetGroup.trim().isEmpty
        ? 'PROXY'
        : settings.proxyTargetGroup.trim();
    _linkageEnabled = settings.proxyLinkageEnabled;
    _autoRestore = settings.proxyAutoRestore;

    _service = ProxyLinkageService(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );

    settings.addListener(_syncFromSettings);
    unawaited(_initialLoad());
  }

  void _syncFromSettings() {
    if (!mounted) return;
    final settings = AppSettings();
    if (settings.proxyLinkageEnabled == _linkageEnabled &&
        settings.proxyAutoRestore == _autoRestore) {
      return;
    }
    setState(() {
      _linkageEnabled = settings.proxyLinkageEnabled;
      _autoRestore = settings.proxyAutoRestore;
    });
  }

  @override
  void dispose() {
    _delayFlushTimer?.cancel();
    AppSettings().removeListener(_syncFromSettings);
    _service.close();
    _urlController.dispose();
    _secretController.dispose();
    _groupController.dispose();
    super.dispose();
  }

  String _formatError(String? error) {
    if (error == null || error.isEmpty) return '未知错误';
    if (error == 'unauthorized_secret') return '密钥不正确';
    if (error.startsWith('http_')) return 'HTTP 状态码: ${error.substring(5)}';
    return error;
  }

  Future<void> _initialLoad() async {
    await _testConnectionInternal(showInlineStatus: true, loadData: true);
  }

  Future<void> _testConnectionInternal({
    required bool showInlineStatus,
    required bool loadData,
  }) async {
    if (!mounted) return;
    setState(() => _testingConnection = true);

    try {
      final result = await _service.testConnection();
      if (!mounted) return;

      setState(() {
        _connectionSuccess = result.alive;
        if (showInlineStatus) {
          _connectionStatus = result.alive
              ? '已连接 · ${result.version ?? 'ok'}'
              : '连接失败：${_formatError(result.error)}';
        }
        _controllerUnreachable = !result.alive;
      });

      if (result.alive && loadData) {
        await _loadGroupsAndNodes();
      } else if (!result.alive) {
        setState(() {
          _nodes = const <ProxyNodeInfo>[];
          _groups = const <ProxyGroupInfo>[];
          _currentNode = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionSuccess = false;
        if (showInlineStatus) {
          _connectionStatus = '连接失败：$e';
        }
        _controllerUnreachable = true;
        _nodes = const <ProxyNodeInfo>[];
        _groups = const <ProxyGroupInfo>[];
        _currentNode = null;
      });
    } finally {
      if (mounted) {
        setState(() => _testingConnection = false);
      }
    }
  }

  Future<void> _testConnectionOnly() async {
    final url = _urlController.text.trim().isEmpty
        ? 'http://127.0.0.1:9090'
        : _urlController.text.trim();
    if (!ProxyLinkageService.isLoopbackControllerUrl(url)) {
      setState(() {
        _connectionSuccess = false;
        _connectionStatus = '仅允许连接本机回环代理控制器（127.0.0.1 / ::1 / localhost）';
        _controllerUnreachable = true;
      });
      return;
    }
    _service.updateConfig(
      controllerUrl: ProxyLinkageService.normalizeControllerUrl(url),
      secret: _secretController.text.trim().isEmpty
          ? null
          : _secretController.text.trim(),
    );
    await _testConnectionInternal(showInlineStatus: true, loadData: true);
  }

  Future<void> _saveAndConnect() async {
    setState(() => _savingConfig = true);

    try {
      final rawUrl = _urlController.text.trim().isEmpty
          ? 'http://127.0.0.1:9090'
          : _urlController.text.trim();
      if (!ProxyLinkageService.isLoopbackControllerUrl(rawUrl)) {
        setState(() {
          _connectionSuccess = false;
          _connectionStatus = '仅允许保存本机回环代理控制器（127.0.0.1 / ::1 / localhost）';
          _controllerUnreachable = true;
        });
        return;
      }
      final url = ProxyLinkageService.normalizeControllerUrl(rawUrl);
      final secret = _secretController.text.trim().isEmpty
          ? null
          : _secretController.text.trim();
      final targetGroup = _groupController.text.trim().isEmpty
          ? 'PROXY'
          : _groupController.text.trim();

      final settings = AppSettings();
      await settings.setProxyControllerUrl(url);
      await settings.setProxySecret(secret);
      await settings.setProxyTargetGroup(targetGroup);

      _service.updateConfig(controllerUrl: url, secret: secret);
      _selectedGroup = targetGroup;

      if (!mounted) return;
      await _testConnectionInternal(showInlineStatus: true, loadData: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionSuccess = false;
        _connectionStatus = '保存或连接失败：$e';
        _controllerUnreachable = true;
      });
    } finally {
      if (mounted) {
        setState(() => _savingConfig = false);
      }
    }
  }

  Future<void> _loadGroupsAndNodes() async {
    try {
      final groups = await _service.getSelectorGroups();
      final savedGroup = AppSettings().proxyTargetGroup.trim();

      var activeGroup = _selectedGroup ?? savedGroup;
      if (groups.isNotEmpty) {
        final match = groups.any((g) => g.name == activeGroup);
        if (!match) {
          activeGroup = groups.first.name;
        }
      }

      final nodes = activeGroup.isEmpty
          ? const <ProxyNodeInfo>[]
          : await _service.listGroupNodes(activeGroup);
      String? now;
      if (activeGroup.isNotEmpty) {
        now = await _service.getCurrentNode(activeGroup);
      }

      if (!mounted) return;
      setState(() {
        _groups = groups;
        _selectedGroup = activeGroup;
        _groupController.text = activeGroup;
        _nodes = nodes;
        _currentNode = now;
        _controllerUnreachable = false;
        _localDelays.clear();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _controllerUnreachable = true);
    }
  }

  Future<void> _refreshCurrentNode() async {
    final group = _selectedGroup;
    if (group == null || group.isEmpty) return;

    try {
      final now = await _service.getCurrentNode(group);
      if (!mounted) return;
      setState(() => _currentNode = now);
    } catch (e, st) {
      logSwallowed(_log, 'refreshCurrentNode', e, st);
    }
  }

  Future<void> _onGroupChanged(String? newGroup) async {
    if (newGroup == null || newGroup.isEmpty) return;

    setState(() {
      _selectedGroup = newGroup;
      _groupController.text = newGroup;
    });

    await AppSettings().setProxyTargetGroup(newGroup);

    try {
      final now = await _service.getCurrentNode(newGroup);
      final nodes = await _service.listGroupNodes(newGroup);
      if (!mounted) return;
      setState(() {
        _currentNode = now;
        _nodes = nodes;
        _localDelays.clear();
      });
    } catch (e, st) {
      logSwallowed(_log, 'onGroupChanged', e, st);
    }
  }

  Future<void> _switchNode(String nodeName) async {
    final group = _selectedGroup;
    if (group == null || group.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('切换失败：未选定策略组')));
      return;
    }
    if (!_nodes.any((n) => n.name == nodeName)) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('节点「$nodeName」不在策略组【$group】中')));
      return;
    }

    try {
      final result = await _service.selectNode(group, nodeName);
      if (!mounted) return;

      if (result.success) {
        setState(() => _currentNode = result.currentNode ?? nodeName);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已切换到 $nodeName')));
        unawaited(_measureNodeDelay(nodeName));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('切换失败：${_formatError(result.error)}')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('切换失败：$e')));
    }
  }

  void _scheduleDelayFlush() {
    if (_delayFlushTimer?.isActive ?? false) return;
    _delayFlushTimer = Timer(const Duration(milliseconds: 250), () {
      _delayFlushTimer = null;
      if (mounted) setState(() {});
    });
  }

  Future<void> _measureNodeDelay(
    String nodeName, {
    bool coalesce = false,
  }) async {
    if (coalesce) {
      _measuringNodes.add(nodeName);
      _scheduleDelayFlush();
    } else {
      setState(() => _measuringNodes.add(nodeName));
    }
    try {
      final delay = await _service.measureDelay(nodeName);
      if (!mounted) return;
      if (coalesce) {
        _localDelays[nodeName] = delay;
        _scheduleDelayFlush();
      } else {
        setState(() => _localDelays[nodeName] = delay);
      }
    } catch (e, st) {
      logSwallowed(_log, 'measureDelay', e, st);
      if (!mounted) return;
      if (coalesce) {
        _localDelays[nodeName] = null;
        _scheduleDelayFlush();
      } else {
        setState(() => _localDelays[nodeName] = null);
      }
    } finally {
      if (mounted) {
        if (coalesce) {
          _measuringNodes.remove(nodeName);
          _scheduleDelayFlush();
        } else {
          setState(() => _measuringNodes.remove(nodeName));
        }
      }
    }
  }

  Future<void> _refreshAll() async {
    if (_refreshingAll) return;
    setState(() => _refreshingAll = true);
    try {
      await _testConnectionInternal(showInlineStatus: false, loadData: true);
    } finally {
      if (mounted) {
        setState(() => _refreshingAll = false);
      }
    }
  }

  Future<void> _measureAllNodes() async {
    if (_measuringAll || _nodes.isEmpty) return;
    setState(() => _measuringAll = true);
    try {
      const concurrency = 4;
      final queue = _nodes.map((n) => n.name).toList(growable: false);
      var index = 0;
      Future<void> worker() async {
        while (mounted && index < queue.length) {
          final name = queue[index++];
          await _measureNodeDelay(name, coalesce: true);
        }
      }

      await Future.wait(
        List<Future<void>>.generate(
          concurrency.clamp(1, queue.length),
          (_) => worker(),
        ),
      );
    } finally {
      _delayFlushTimer?.cancel();
      _delayFlushTimer = null;
      if (mounted) {
        setState(() => _measuringAll = false);
      }
    }
  }

  Color _delayColor(int? delay, PilotThemeTokens tokens) {
    if (delay == null) return tokens.textTertiary;
    if (delay < 200) return tokens.success;
    if (delay < 500) return tokens.warning;
    return tokens.danger;
  }

  Widget _panel(
    PilotThemeTokens tokens, {
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isMobileShell = MediaQuery.sizeOf(context).width < 840;
    final bottomPad =
        MediaQuery.paddingOf(context).bottom +
        (widget.embeddedInHub && isMobileShell ? 96.0 : 32.0);

    final listBody = RefreshIndicator(
      onRefresh: _refreshAll,
      color: tokens.primary,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            sliver: SliverList.list(
              children: [
                _buildConnectionCard(tokens),
                const SizedBox(height: 12),
                _buildSelectorGroupCard(tokens),
                const SizedBox(height: 12),
                _buildCurrentNodeCard(tokens),
              ],
            ),
          ),
          ..._buildNodeListSlivers(tokens),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
            sliver: SliverToBoxAdapter(
              child: _buildAutomationCard(tokens),
            ),
          ),
        ],
      ),
    );

    if (widget.embeddedInHub) {
      return listBody;
    }

    return StyledHeaderScaffold(
      showBackButton: ModalRoute.of(context)?.canPop ?? false,
      title: '代理控制台',
      subtitle: '不切卡也能单独切换节点 · FlClash / Mihomo 外部控制',
      actions: [
        IconButton(
          tooltip: '刷新所有状态',
          icon: _refreshingAll
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.primary,
                  ),
                )
              : Icon(Icons.refresh_rounded, color: tokens.textSecondary),
          onPressed: _refreshingAll ? null : _refreshAll,
        ),
      ],
      body: listBody,
    );
  }

  Widget _buildConnectionCard(PilotThemeTokens tokens) {
    final urlField = PilotLabeledField(
      label: '控制器地址 (本机回环)',
      child: TextField(
        controller: _urlController,
        style: tokens.tabularStyle(fontSize: 12.5, letterSpacing: -0.15),
        decoration: const InputDecoration(
          hintText: 'http://127.0.0.1:9090',
          contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 11),
        ),
      ),
    );

    final groupField = PilotLabeledField(
      label: '默认策略组',
      child: TextField(
        controller: _groupController,
        style: tokens.tabularStyle(fontSize: 12.5),
        decoration: const InputDecoration(
          hintText: 'PROXY',
          contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 11),
        ),
      ),
    );

    return _panel(
      tokens,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackVertically = constraints.maxWidth < 330;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PilotIconBox(
                    icon: Icons.router_outlined,
                    tone: _connectionSuccess ? tokens.success : tokens.primary,
                    size: 34,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '控制器连接',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  if (widget.embeddedInHub)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '刷新所有状态',
                      icon: _refreshingAll
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.primary,
                              ),
                            )
                          : Icon(
                              Icons.refresh_rounded,
                              size: 19,
                              color: tokens.textSecondary,
                            ),
                      onPressed: _refreshingAll ? null : _refreshAll,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              // 68% : 32% Business-Proportional Controller + Target Group Split
              if (stackVertically) ...[
                urlField,
                const SizedBox(height: 10),
                groupField,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 68, child: urlField),
                    const SizedBox(width: 8),
                    Expanded(flex: 32, child: groupField),
                  ],
                ),
              const SizedBox(height: 10),
              PilotLabeledField(
                label: '控制器密钥 (Secret)',
                child: TextField(
                  controller: _secretController,
                  obscureText: true,
                  style: tokens.tabularStyle(fontSize: 13),
                  decoration: const InputDecoration(hintText: '留空表示无密钥'),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    flex: 52,
                    child: SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _savingConfig ? null : _saveAndConnect,
                        icon: _savingConfig
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 17),
                        label: const Text(
                          '保存并连接',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 48,
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _testingConnection
                            ? null
                            : _testConnectionOnly,
                        icon: _testingConnection
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: tokens.primary,
                                ),
                              )
                            : const Icon(Icons.sensors_outlined, size: 17),
                        label: const Text(
                          '仅测试连接',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_connectionStatus != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: tokens.semanticPillDecoration(
                    _connectionSuccess ? tokens.success : tokens.danger,
                    radius: tokens.smallRadius,
                  ),
                  child: Text(
                    _connectionStatus!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _connectionSuccess
                          ? tokens.success
                          : tokens.danger,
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

  Widget _buildSelectorGroupCard(PilotThemeTokens tokens) {
    final groupList = _groups;
    final currentValue = _selectedGroup;
    final hasMatch = groupList.any((g) => g.name == currentValue);
    final effectiveValue = hasMatch
        ? currentValue
        : (groupList.isNotEmpty ? groupList.first.name : null);

    return _panel(
      tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.account_tree_rounded,
                tone: tokens.violet,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '活跃策略组切换',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(effectiveValue),
            initialValue: effectiveValue,
            isExpanded: true,
            dropdownColor: tokens.surface,
            hint: Text(
              groupList.isEmpty ? '连接控制器后加载策略组' : '选择策略组',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: tokens.textTertiary),
            ),
            disabledHint: Text(
              '未加载策略组（请先连接控制器）',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: tokens.textTertiary),
            ),
            items: groupList.map((g) {
              return DropdownMenuItem<String>(
                value: g.name,
                child: Text(
                  '${g.name} (${g.all.length} 个节点)',
                  overflow: TextOverflow.ellipsis,
                  style: tokens.tabularStyle(
                    fontSize: 13.5,
                    color: tokens.textPrimary,
                  ),
                ),
              );
            }).toList(),
            onChanged: groupList.isEmpty ? null : _onGroupChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentNodeCard(PilotThemeTokens tokens) {
    final hasNode = _currentNode != null && _currentNode!.isNotEmpty;
    return _panel(
      tokens,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          PilotIconBox(
            icon: Icons.hub_rounded,
            tone: hasNode ? tokens.success : tokens.cyan,
            size: 34,
            iconSize: 17,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: '当前生效节点：',
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                children: [
                  TextSpan(
                    text: _currentNode ?? '未知',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: hasNode ? tokens.success : tokens.primary,
                    ),
                  ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            onPressed: _refreshCurrentNode,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('刷新'),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildNodeListSlivers(PilotThemeTokens tokens) {
    if (_controllerUnreachable) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(
            child: _panel(
              tokens,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_off_rounded, size: 42, color: tokens.danger),
                    const SizedBox(height: 10),
                    Text(
                      '控制器不可达，请检查地址与 FlClash / Mihomo 的「外部控制」是否开启。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ];
    }

    if (_nodes.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(
            child: _panel(
              tokens,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Center(
                child: Text(
                  '暂无可用节点',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverToBoxAdapter(
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(tokens.cardRadius),
              ),
              border: Border(
                top: BorderSide(color: tokens.border),
                left: BorderSide(color: tokens.border),
                right: BorderSide(color: tokens.border),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PilotIconBox(
                      icon: Icons.dns_rounded,
                      tone: tokens.cyan,
                      size: 34,
                      iconSize: 17,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '策略组【${_selectedGroup ?? '—'}】节点 (${_nodes.length})',
                        style: tokens.tabularStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _measuringAll ? null : _measureAllNodes,
                      icon: _measuringAll
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.primary,
                              ),
                            )
                          : const Icon(Icons.speed_rounded, size: 16),
                      label: const Text('全部测速'),
                    ),
                  ],
                ),
                Divider(height: 16, color: tokens.borderSubtle),
              ],
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.builder(
          itemCount: _nodes.length,
          itemBuilder: (context, index) => _buildNodeSliverItem(tokens, index),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverToBoxAdapter(
          child: Container(
            height: 14,
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.vertical(
                bottom: Radius.circular(tokens.cardRadius),
              ),
              border: Border(
                bottom: BorderSide(color: tokens.border),
                left: BorderSide(color: tokens.border),
                right: BorderSide(color: tokens.border),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildNodeSliverItem(PilotThemeTokens tokens, int index) {
    final node = _nodes[index];
    final isCurrent = _currentNode != null && _currentNode == node.name;
    final delay = _localDelays.containsKey(node.name)
        ? _localDelays[node.name]
        : node.delay;
    final isMeasuring = _measuringNodes.contains(node.name);
    final delayTone = _delayColor(delay, tokens);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(
          left: BorderSide(color: tokens.border),
          right: BorderSide(color: tokens.border),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, index == 0 ? 0 : 6, 14, 0),
        child: Material(
          color: isCurrent ? tokens.surfaceActive : tokens.cockpitSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            side: BorderSide(
              color: isCurrent ? tokens.borderActive : tokens.borderSubtle,
              width: isCurrent ? 1.45 : 1.0,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            onTap: isCurrent ? null : () => _switchNode(node.name),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 9,
              ),
              child: Row(
                children: [
                  if (isCurrent) ...[
                    Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: tokens.success,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isCurrent
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: isCurrent
                                ? tokens.primary
                                : tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: tokens.neutralPillDecoration(
                                radius: 5,
                              ),
                              child: Text(
                                node.type,
                                style: tokens.tabularStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              delay == null ? '—' : '$delay ms',
                              style: tokens.tabularStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: delayTone,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '测速',
                    icon: isMeasuring
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: tokens.primary,
                            ),
                          )
                        : Icon(
                            Icons.speed_rounded,
                            size: 19,
                            color: tokens.textSecondary,
                          ),
                    onPressed: isMeasuring
                        ? null
                        : () => _measureNodeDelay(node.name),
                  ),
                  if (isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: tokens.semanticPillDecoration(
                        tokens.success,
                        radius: 8,
                      ),
                      child: Text(
                        '● 使用中',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.success,
                        ),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: () => _switchNode(node.name),
                      child: const Text('切换'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAutomationCard(PilotThemeTokens tokens) {
    return _panel(
      tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.bolt_rounded,
                tone: tokens.gold,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Text(
                '自动化设置',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '切卡时自动按卡国别切节点',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '仅在切卡事件发生时生效；关闭后在此控制台仍可随时手动切换节点',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PilotSwitch(
                value: _linkageEnabled,
                onChanged: (v) async {
                  setState(() => _linkageEnabled = v);
                  await AppSettings().setProxyLinkageEnabled(v);
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: tokens.borderSubtle),
          ),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '切回默认卡时还原切卡前的节点',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '仅在主卡还原回滚时自动生效；在此页面手动切换节点不受此开关限制',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PilotSwitch(
                value: _autoRestore,
                onChanged: (v) async {
                  setState(() => _autoRestore = v);
                  await AppSettings().setProxyAutoRestore(v);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
