import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../adapter/remote/remocard_adapter.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../widgets/common/loading_spinner.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/styled_header_scaffold.dart';

class RemoteSettingsPage extends StatefulWidget {
  const RemoteSettingsPage({super.key});

  @override
  State<RemoteSettingsPage> createState() => _RemoteSettingsPageState();
}

class _RemoteSettingsPageState extends State<RemoteSettingsPage> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '33777');
  final _passwordController = TextEditingController();
  final _globalPasswordController = TextEditingController();
  bool _useHttps = false;
  bool _isConnecting = false;
  String? _connectionError;

  @override
  void initState() {
    super.initState();
    _globalPasswordController.text = AppSettings().remoCardPassword ?? '';
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _passwordController.dispose();
    _globalPasswordController.dispose();
    super.dispose();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _connectAndAdd() async {
    final host = _hostController.text.trim();
    final port = _portController.text.trim();
    if (host.isEmpty || port.isEmpty) return;

    setState(() {
      _isConnecting = true;
      _connectionError = null;
    });

    try {
      String scheme = _useHttps ? 'https' : 'http';
      String cleanHost = host;

      if (host.startsWith('http://')) {
        cleanHost = host.substring(7);
        scheme = 'http';
      } else if (host.startsWith('https://')) {
        cleanHost = host.substring(8);
        scheme = 'https';
      }

      if (cleanHost.contains(':')) {
        cleanHost = cleanHost.split(':')[0];
      }

      var uri = Uri(scheme: scheme, host: cleanHost, port: int.tryParse(port));
      if (_passwordController.text.isNotEmpty) {
        uri = uri.replace(userInfo: ':${_passwordController.text}');
      }

      var finalUrl = uri.toString();
      if (finalUrl.endsWith('/')) {
        finalUrl = finalUrl.substring(0, finalUrl.length - 1);
      }

      await RemoCardAdapter(finalUrl).listReaders();
      await AppSettings().addRemoCardUrl(finalUrl);

      _hostController.clear();
      _passwordController.clear();

      if (mounted) {
        final tokens = PilotThemeTokens.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.serverAddedSuccessfully,
            ),
            backgroundColor: tokens.successSolid,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        setState(() {
          _connectionError =
              '${l10n.connectionFailed}: ${e.toString().split('\n').first}';
          if (e.toString().contains('Invalid session') ||
              e.toString().contains('401')) {
            _connectionError = l10n.authFailedCheckPassword;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isConnecting = false;
        });
      }
    }
  }

  InputDecoration _inputDecoration(
    PilotThemeTokens tokens, {
    String? hintText,
    IconData? prefixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(fontSize: 13, color: tokens.textTertiary),
      prefixIcon: prefixIcon == null
          ? null
          : Icon(prefixIcon, size: 17, color: tokens.textSecondary),
      prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 44),
      filled: true,
      fillColor: tokens.cockpitSurface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.borderActive, width: 1.4),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final isZh = _isZh(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final urls = settings.remoCardUrls;

        return StyledHeaderScaffold(
          title: l10n.remoteReaders,
          subtitle: l10n.remoteReadersSubtitle,
          body: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
            children: [
              // Add New Server Card
              Container(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.cardRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                      child: Row(
                        children: [
                          PilotIconBox(
                            icon: Icons.dns_rounded,
                            tone: tokens.primary,
                            size: 38,
                            iconSize: 19,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.addNewServer,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isZh
                                      ? '接入局域网或公网 RemoCard 远端智能卡读卡服务'
                                      : 'Connect a LAN or public RemoCard smart-card endpoint',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: tokens.borderSubtle),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: () => settings.setAutoLoadRemoteDevices(
                          !settings.autoLoadRemoteDevices,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.autoLoadRemotes,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      l10n.autoLoadRemotesSubtitle,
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
                                value: settings.autoLoadRemoteDevices,
                                onChanged: settings.setAutoLoadRemoteDevices,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.borderSubtle),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PilotSegmentedBar(
                            compact: true,
                            selectedIndex: _useHttps ? 1 : 0,
                            onChanged: (idx) =>
                                setState(() => _useHttps = idx == 1),
                            items: [
                              PilotSegmentItem(
                                label: isZh ? 'HTTP 局域网' : 'HTTP',
                                icon: Icons.lock_open_rounded,
                              ),
                              PilotSegmentItem(
                                label: isZh ? 'HTTPS 加密传输' : 'HTTPS TLS',
                                icon: Icons.lock_rounded,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          // 72% : 28% Business-Proportional Host : Port Grid
                          PilotAdaptiveRow(
                            minWidth: 290,
                            flexes: const [72, 28],
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              PilotLabeledField(
                                label: l10n.hostIpLabel,
                                child: SizedBox(
                                  height: 44,
                                  child: TextField(
                                    controller: _hostController,
                                    enabled: !_isConnecting,
                                    style: tokens.monoStyle(fontSize: 13),
                                    decoration: _inputDecoration(
                                      tokens,
                                      hintText: '192.168.1.10',
                                      prefixIcon: Icons.lan_outlined,
                                    ),
                                  ),
                                ),
                              ),
                              PilotLabeledField(
                                label: l10n.portLabel,
                                child: SizedBox(
                                  height: 44,
                                  child: TextField(
                                    controller: _portController,
                                    enabled: !_isConnecting,
                                    keyboardType: TextInputType.number,
                                    style: tokens.tabularStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    decoration: _inputDecoration(
                                      tokens,
                                      hintText: '33777',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, box) {
                              final stack =
                                  box.maxWidth < 330 ||
                                  MediaQuery.textScalerOf(context).scale(1.0) >
                                      1.2;
                              final pwField = PilotLabeledField(
                                label: l10n.passwordOptionalLabel,
                                child: SizedBox(
                                  height: 44,
                                  child: TextField(
                                    controller: _passwordController,
                                    enabled: !_isConnecting,
                                    obscureText: true,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: tokens.textPrimary,
                                    ),
                                    decoration: _inputDecoration(
                                      tokens,
                                      hintText: isZh
                                          ? '留空则使用全局默认密码'
                                          : 'Optional server password',
                                      prefixIcon: Icons.password_rounded,
                                    ),
                                    onSubmitted: (_) => _connectAndAdd(),
                                  ),
                                ),
                              );
                              final connectBtn = SizedBox(
                                width: stack ? double.infinity : null,
                                height: 44,
                                child: FilledButton.icon(
                                  onPressed: _isConnecting
                                      ? null
                                      : _connectAndAdd,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: tokens.primarySolid,
                                    foregroundColor: tokens.switchThumbOn,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        tokens.smallRadius,
                                      ),
                                    ),
                                  ),
                                  icon: _isConnecting
                                      ? LoadingSpinner(
                                          size: 16,
                                          strokeWidth: 2,
                                          color: tokens.switchThumbOn,
                                        )
                                      : const Icon(Icons.add_rounded, size: 18),
                                  label: Text(
                                    isZh ? '验证并添加' : 'Connect',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              );
                              if (stack) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    pwField,
                                    const SizedBox(height: 10),
                                    connectBtn,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(child: pwField),
                                  const SizedBox(width: 10),
                                  connectBtn,
                                ],
                              );
                            },
                          ),
                          if (_connectionError != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: tokens.semanticPillDecoration(
                                tokens.danger,
                                radius: tokens.smallRadius,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    size: 18,
                                    color: tokens.danger,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _connectionError!,
                                      style: TextStyle(
                                        color: tokens.danger,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Default Password Card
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
                    Row(
                      children: [
                        PilotIconBox(
                          icon: Icons.vpn_key_rounded,
                          tone: tokens.secondary,
                          size: 36,
                          iconSize: 18,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isZh ? '全局默认密码' : 'Default Password',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isZh
                                    ? '当远端节点 URL 未单独携带凭据时自动启用该默认密码'
                                    : 'Used when no password is specified in the URL.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (context, box) {
                        final stack =
                            box.maxWidth < 320 ||
                            MediaQuery.textScalerOf(context).scale(1.0) > 1.2;
                        final field = SizedBox(
                          height: 44,
                          child: TextField(
                            controller: _globalPasswordController,
                            obscureText: true,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: tokens.textPrimary,
                            ),
                            decoration: _inputDecoration(
                              tokens,
                              hintText: l10n.passwordOptionalLabel,
                              prefixIcon: Icons.key_rounded,
                            ),
                          ),
                        );
                        final saveBtn = SizedBox(
                          width: stack ? double.infinity : null,
                          height: 44,
                          child: FilledButton.tonalIcon(
                            onPressed: () {
                              final val = _globalPasswordController.text.isEmpty
                                  ? null
                                  : _globalPasswordController.text;
                              AppSettings().setRemoCardPassword(val);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isZh ? '默认连接密码已保存' : 'Default password saved',
                                  ),
                                  backgroundColor: tokens.successSolid,
                                ),
                              );
                              FocusScope.of(context).unfocus();
                            },
                            icon: const Icon(Icons.save_rounded, size: 17),
                            label: Text(
                              isZh ? '保存' : 'Save',
                              style: const TextStyle(
                                fontSize: 13,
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
                              saveBtn,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: field),
                            const SizedBox(width: 10),
                            saveBtn,
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),

              if (urls.isNotEmpty) ...[
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 8),
                  child: Text(
                    l10n.configuredServers.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: tokens.textSecondary,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                for (final url in urls) _buildUrlCard(context, tokens, url),
              ],

              const SizedBox(height: 20),

              // Download RemoCard Hero Pod
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: tokens.heroCardGradient,
                  borderRadius: BorderRadius.circular(tokens.cardRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        PilotIconBox(
                          icon: Icons.android_rounded,
                          tone: tokens.primary,
                          size: 40,
                          iconSize: 21,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.downloadRemoCard,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                l10n.remoCardAndroidApp,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 45,
                      child: OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse('https://github.com/iebb/remocard/releases'),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: tokens.surfaceElevated,
                          foregroundColor: tokens.primary,
                          side: BorderSide(
                            color: tokens.borderActive.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              tokens.smallRadius + 1,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          l10n.getRemoCardGitHub,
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
              const SizedBox(height: 16),

              // Usage Instructions Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.cardRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        PilotIconBox(
                          icon: Icons.menu_book_rounded,
                          tone: tokens.cyan,
                          size: 32,
                          iconSize: 16,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          l10n.instructions,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '${l10n.instruction1}\n'
                      '${l10n.instruction2}\n'
                      '${l10n.instruction3}\n'
                      '${l10n.instruction4}',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.55,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUrlCard(
    BuildContext context,
    PilotThemeTokens tokens,
    String url,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final isHttps = url.startsWith('https');
    final tone = isHttps ? tokens.success : tokens.warning;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            PilotIconBox(
              icon: isHttps ? Icons.lock_rounded : Icons.lock_open_rounded,
              tone: tone,
              size: 36,
              iconSize: 18,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    url,
                    style: tokens.monoStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6.5,
                      vertical: 1.5,
                    ),
                    decoration: tokens.semanticPillDecoration(tone, radius: 5),
                    child: Text(
                      isHttps ? l10n.secureHttps : l10n.insecureHttp,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: tone,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.copy,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                Icons.copy_rounded,
                color: tokens.textSecondary,
                size: 18,
              ),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: url));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l10n.urlCopied),
                    duration: const Duration(seconds: 1),
                  ),
                );
              },
            ),
            IconButton(
              tooltip: l10n.delete,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                Icons.delete_outline_rounded,
                color: tokens.danger,
                size: 19,
              ),
              onPressed: () => AppSettings().removeRemoCardUrl(url),
            ),
          ],
        ),
      ),
    );
  }
}
