import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../adapter/qrtr/qrtr_host.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:logging/logging.dart';
import '../services/database_service.dart';
import '../adapter/ble/ble_manager.dart';
import '../services/nbridge_service.dart';
import '../services/rsp_proxy_config.dart';
import '../services/secure_vault_service.dart';
import '../utils/platform_adapter.dart';
import '../utils/imei_codec.dart';
import '../utils/swallowed_error.dart';
import '../version.dart';
import '../config.dart';
import 'build_capabilities.dart';
import '../services/location_mapping_resolver.dart';
import '../theme/pilot_theme_tokens.dart';
import 'package:yaml/yaml.dart';

class BrowserTabConfig {
  final String title;
  final String url;
  final String icon;
  final String label;
  final bool toggleAllowed;
  final bool enabledByDefault;
  bool isEnabled;

  BrowserTabConfig({
    required this.title,
    required this.url,
    required this.icon,
    required this.label,
    required this.toggleAllowed,
    required this.enabledByDefault,
    this.isEnabled = true,
  });
}

enum PhoneFormatStrategy {
  internationalOnly, // E.164 Int'l Only
  internationalAndMobile, // Int'l & Mobile (National)
  internationalAndAll, // Int'l & All National
  off, // Off
}

enum ProfileSortType { none, iccid, country, nickname, keepAlive }

enum AppThemeType { custom, stock }

enum NicknameRedactionMode { none, redactPhoneNumbers, hideNickname }

enum OperatorRedactionMode { none, countryName }

enum TagsRedactionMode { none, hideTags }

enum IconRedactionMode { none, hideIcon, randomIcon }

enum FlagRedactionMode { none, hideFlag, shuffledFlags }

class AppSettings extends ChangeNotifier {
  static final Logger _log = Logger('AppSettings');
  static final AppSettings _instance = AppSettings._internal();
  factory AppSettings() => _instance;
  AppSettings._internal();

  SharedPreferences? _prefs;
  SecureVaultService _secureVault = const SecureVaultService();
  int _remoCardPasswordWriteSeq = 0;
  int _proxySecretWriteSeq = 0;

  @visibleForTesting
  void debugSetSecureVault(SecureVaultService vault) {
    _secureVault = vault;
  }

  Future<String?> _readProtectedSecret(String key) async {
    final raw = _prefs?.getString(key);
    if (raw == null) return null;
    if (raw.isEmpty) return raw;
    if (SecureVaultService.isEncrypted(raw)) {
      final plain = await _secureVault.unprotect(raw);
      if (SecureVaultService.isEncrypted(plain)) {
        _log.warning(
          'Failed to decrypt protected setting "$key"; treating as unset',
        );
        return null;
      }
      return plain;
    }
    final encrypted = await _secureVault.protect(raw);
    if (SecureVaultService.isEncrypted(encrypted) &&
        _prefs?.getString(key) == raw) {
      await _prefs?.setString(key, encrypted);
    }
    return raw;
  }
  final String _version = kAppVersion;
  final String _buildNumber = kAppBuildNumber;
  String _packageName = '';

  String get version => _version;
  String get buildNumber => _buildNumber;
  String get commitHash => kCommitHash;
  String get versionDisplay => _version.startsWith('beta') ? _version : 'v$_version b$_buildNumber';
  String get packageName =>
      _packageName.isNotEmpty ? _packageName : 'io.github.wangskaa.esimroampilot.multi';

  String _flavorFileVariant = '';

  bool get isEsim9Build {
    const environmentVariant = String.fromEnvironment(
      'APP_VARIANT',
      defaultValue: '',
    );
    return BuildCapabilities.isEsim9Build(
      compileTimeFlag: kIsEsim9,
      environmentVariant: environmentVariant,
      flavorVariant: _flavorFileVariant,
      packageName: _packageName,
    );
  }

  String get variant {
    // A positive 9eSIM signal always wins so a stale flavor asset cannot
    // accidentally enable build-specific features.
    if (isEsim9Build) return 'esim9';

    // 1. Check if explicitly defined in build environment
    const String envVariant = String.fromEnvironment(
      'APP_VARIANT',
      defaultValue: '',
    );
    if (envVariant.isNotEmpty) {
      return BuildCapabilities.variantForPlatform(
        envVariant,
        isAndroid: PlatformX.isAndroid,
      );
    }

    // Public Android identity wins over stale rebranding assets.
    if (PlatformX.isAndroid && _packageName.endsWith('.open')) {
      return 'community';
    }
    if (PlatformX.isAndroid &&
        kIsPrivileged &&
        (_flavorFileVariant == 'open' ||
            _flavorFileVariant == 'community' ||
            _flavorFileVariant == 'store')) {
      return 'community-rooted';
    }

    // 2. Check if flavor.json defines a variant
    if (_flavorFileVariant.isNotEmpty) {
      return BuildCapabilities.variantForPlatform(
        _flavorFileVariant,
        isAndroid: PlatformX.isAndroid,
      );
    }

    // 3. Check package name suffixes
    if (_packageName.endsWith('.multi') || _packageName.endsWith('.m')) {
      return 'multi';
    }
    if (_packageName.endsWith('.sekiu')) return 'sekiu';
    if (_packageName.endsWith('.yellow')) return 'yellow';
    if (_packageName.endsWith('.std')) return 'std';

    // 4. Check for privileged build flag
    if (kIsPrivileged) return 'privileged';

    return '';
  }

  String get logoAsset {
    if (variant == 'community' || variant == 'community-rooted') {
      return 'assets/logo-community.png';
    }
    return 'assets/logo.png';
  }

  String get appName {
    final v = variant;
    if (v == 'esim9') return '9eSIM';
    if (v == 'nexus' || v == 'm' || v == 'matrix' || v == 'roampilot') {
      return 'SimPilot';
    }
    if (v == 'community') return 'SimPilot';
    if (v == 'community-rooted') return 'SimPilot Root';
    return 'SimPilot';
  }

  String get userAgent {
    final os = PlatformX.operatingSystem;
    final v = variant.isEmpty ? 'std' : variant;
    return 'NekokoLPA/$v/$os/$version/$buildNumber NekokoApp';
  }

  bool _isOnline = true;
  bool get isOnline => _isOnline;

  void setOnline(bool value) {
    if (_isOnline != value) {
      _isOnline = value;
      notifyListeners();
    }
  }

  ThemeMode _themeMode = ThemeMode.system;
  ThemeMode get themeMode => _themeMode;
  bool get isDarkMode => _themeMode == ThemeMode.dark;

  AppThemeType _themeType = AppThemeType.custom;
  AppThemeType get themeType => _themeType;

  RoamThemePreset _themePreset = RoamThemePreset.titanium;
  RoamThemePreset get themePreset => _themePreset;

  bool _compactProfileCards = false;
  bool get compactProfileCards => _compactProfileCards;

  bool _autoLoadProfiles = true;
  bool get autoLoadProfiles => _autoLoadProfiles;

  bool _autoLoadRemoteDevices = false;
  bool get autoLoadRemoteDevices => _autoLoadRemoteDevices;

  bool _developerModeEnabled = false;
  bool get developerModeEnabled => _developerModeEnabled;

  bool _notifProcessInitialLoad = false;
  bool get notifProcessInitialLoad => _notifProcessInitialLoad;

  bool _notifProcessAfterSwitch = true;
  bool get notifProcessAfterSwitch => _notifProcessAfterSwitch;

  bool _notifProcessAfterDeletion = true;
  bool get notifProcessAfterDeletion =>
      _developerModeEnabled ? _notifProcessAfterDeletion : true;

  bool _notifProcessBeforeDownload = true;
  bool get notifProcessBeforeDownload =>
      _developerModeEnabled ? _notifProcessBeforeDownload : true;

  bool _notifProcessAfterInstall = true;
  bool get notifProcessAfterInstall =>
      _developerModeEnabled ? _notifProcessAfterInstall : true;

  // Notification Process Settings
  // Install
  bool _notifAutoSendInstall = true;
  bool get notifAutoSendInstall => _notifAutoSendInstall;
  bool _notifAutoRemoveInstall = true;
  bool get notifAutoRemoveInstall =>
      _notifAutoRemoveInstall && _notifAutoSendInstall;
  bool _notifDeleteWithoutSendingInstall = false;
  bool get notifDeleteWithoutSendingInstall =>
      _notifDeleteWithoutSendingInstall;

  // Enable
  bool _notifAutoSendEnable = false;
  bool get notifAutoSendEnable => _notifAutoSendEnable;
  bool _notifAutoRemoveEnable = false;
  bool get notifAutoRemoveEnable =>
      _notifAutoRemoveEnable && _notifAutoSendEnable;
  bool _notifDeleteWithoutSendingEnable = true;
  bool get notifDeleteWithoutSendingEnable => _notifDeleteWithoutSendingEnable;

  // Disable
  bool _notifAutoSendDisable = false;
  bool get notifAutoSendDisable => _notifAutoSendDisable;
  bool _notifAutoRemoveDisable = false;
  bool get notifAutoRemoveDisable =>
      _notifAutoRemoveDisable && _notifAutoSendDisable;
  bool _notifDeleteWithoutSendingDisable = true;
  bool get notifDeleteWithoutSendingDisable =>
      _notifDeleteWithoutSendingDisable;

  // Deletion
  bool _notifAutoSendDelete = true;
  bool get notifAutoSendDelete => _notifAutoSendDelete;
  bool _notifAutoRemoveDelete = true;
  bool get notifAutoRemoveDelete =>
      _notifAutoRemoveDelete && _notifAutoSendDelete;
  bool _notifDeleteWithoutSendingDelete = false;
  bool get notifDeleteWithoutSendingDelete => _notifDeleteWithoutSendingDelete;

  // Size Unit
  String _sizeUnit = "settings_item_unit_adaptive_si";
  String get sizeUnit => _sizeUnit;

  String? _lastSelectedReader;
  String? get lastSelectedReader => _lastSelectedReader;

  bool _forceDeviceDropdown = false;
  bool get forceDeviceDropdown => _forceDeviceDropdown;

  bool _enableNekokoStats = false;
  bool get enableNekokoStats => _enableNekokoStats;

  bool _estimateProfileSize = true;
  bool get estimateProfileSize => _estimateProfileSize;

  bool _enableProfileStatusEnhancer = true;
  bool get enableProfileStatusEnhancer => _enableProfileStatusEnhancer;

  bool _revealSensitiveProfileData = false;
  bool get revealSensitiveProfileData => _revealSensitiveProfileData;

  bool _enableUpdateCheck = true;
  bool get enableUpdateCheck => _enableUpdateCheck;

  /// When the update feed was last read, and for which build.
  int? _lastUpdateCheckAtMillis;
  int get lastUpdateCheckAtMillis => _lastUpdateCheckAtMillis ?? 0;
  int _lastUpdateCheckBuild = 0;
  int get lastUpdateCheckBuild => _lastUpdateCheckBuild;

  /// The newest version the user was told about, and the one they dismissed.
  int _lastNotifiedUpdateBuild = 0;
  int get lastNotifiedUpdateBuild => _lastNotifiedUpdateBuild;
  int _dismissedUpdateBuild = 0;
  int get dismissedUpdateBuild => _dismissedUpdateBuild;

  DateTime? get lastUpdateCheckAt => lastUpdateCheckAtMillis > 0
      ? DateTime.fromMillisecondsSinceEpoch(lastUpdateCheckAtMillis)
      : null;

  Future<void> recordUpdateCheck(int build) async {
    _lastUpdateCheckBuild = build;
    _lastUpdateCheckAtMillis = DateTime.now().millisecondsSinceEpoch;
    await _prefs?.setInt('lastUpdateCheckAtMillis', _lastUpdateCheckAtMillis!);
    await _prefs?.setInt('lastUpdateCheckBuild', build);
  }

  Future<void> recordUpdateNotified(int build) async {
    if (_lastNotifiedUpdateBuild == build) return;
    _lastNotifiedUpdateBuild = build;
    await _prefs?.setInt('lastNotifiedUpdateBuild', build);
    notifyListeners();
  }

  Future<void> recordUpdateDismissed(int build) async {
    if (_dismissedUpdateBuild == build) return;
    _dismissedUpdateBuild = build;
    await _prefs?.setInt('dismissedUpdateBuild', build);
    notifyListeners();
  }

  RspProxyMode _rspProxyMode = RspProxyMode.direct;
  String _rspForwardProxyProtocol = 'http';
  String _rspForwardProxyHost = '';
  int? _rspForwardProxyPort;
  String _rspReverseProxyUrlPrefix = '';

  RspProxyMode get rspProxyMode => _rspProxyMode;
  String get rspForwardProxyProtocol => _rspForwardProxyProtocol;
  String get rspForwardProxyHost => _rspForwardProxyHost;
  int? get rspForwardProxyPort => _rspForwardProxyPort;
  String get rspReverseProxyUrlPrefix => _rspReverseProxyUrlPrefix;

  RspProxyConfig get rspProxyConfig => RspProxyConfig(
    mode: _rspProxyMode,
    forwardProtocol: _rspForwardProxyProtocol,
    forwardHost: _rspForwardProxyHost,
    forwardPort: _rspForwardProxyPort,
    reverseUrlPrefix: _rspReverseProxyUrlPrefix,
  );

  /// Opt-in strict TLS certificate verification for SM-DP+ ES9+ connections
  /// (trusting System WebPKI CAs + bundled GSMA Live Root CIs). Off by default
  /// so legacy/non-standard carrier SM-DP+ chains continue working out of the box.
  bool _strictSmdpTlsVerification = false;
  bool get strictSmdpTlsVerification => _strictSmdpTlsVerification;

  Future<void> setStrictSmdpTlsVerification(bool value) async {
    final changed = _strictSmdpTlsVerification != value;
    _strictSmdpTlsVerification = value;
    await _prefs?.setBool('strictSmdpTlsVerification', value);
    if (changed) notifyListeners();
  }

  /// Opt-in LAN RFC1918 cleartext HTTP binding for the `:8787` remote gateway.
  /// Off by default so connecting to public Wi-Fi (airports, hotels, cafes)
  /// never exposes the cleartext HTTP listener outside loopback / Tailscale.
  bool _gatewayAllowLanHttp = false;
  bool get gatewayAllowLanHttp => _gatewayAllowLanHttp;

  Future<void> setGatewayAllowLanHttp(bool value) async {
    final changed = _gatewayAllowLanHttp != value;
    _gatewayAllowLanHttp = value;
    await _prefs?.setBool('gatewayAllowLanHttp', value);
    if (changed) notifyListeners();
  }

  bool get ensureSingleChannel => true;

  // Connection
  int _mss = 240;
  int get mss => _mss;

  String? _locale;
  String? get locale => _locale;

  List<String> _aids = [
    "A06573746B6D65FFFF4953442D522030", // eSTKme SE0 (Slot 1 - primary)
    "A06573746B6D65FFFF4953442D522031", // eSTKme SE1 (Slot 2 - ESTK Max)
    "A0000005591010FFFFFFFF8900000100", // Standard GSMA SGP.22 ISD-R
    "A0000005591010FFFFFFFF8900050500",
    "A0000005591010000000008900000300",
    "A0000005591010FFFFFFFF8900000177",
  ];
  List<String> get aids => _aids;

  List<String> _remoCardUrls = [];
  bool _showProfileSearch = true; // Will be initialized based on platform
  bool get showProfileSearch => _showProfileSearch;

  Future<void> setShowProfileSearch(bool value) async {
    if (_showProfileSearch == value) return;
    _showProfileSearch = value;
    await _prefs?.setBool('showProfileSearch', value);
    notifyListeners();
  }

  bool _showHardwareTab = true;
  bool get showHardwareTab => _showHardwareTab;

  Future<void> setShowHardwareTab(bool value) async {
    if (_showHardwareTab == value) return;
    _showHardwareTab = value;
    await _prefs?.setBool('showHardwareTab', value);
    notifyListeners();
  }

  bool _enableBrowser = true;
  bool get enableBrowser => _enableBrowser;

  Future<void> setEnableBrowser(bool value) async {
    if (_enableBrowser == value) return;
    _enableBrowser = value;
    await _prefs?.setBool('enableBrowser', value);
    notifyListeners();
  }

  ProfileSortType _profileSortType = ProfileSortType.none;
  ProfileSortType get profileSortType => _profileSortType;

  bool _sortAscending = true;
  bool get sortAscending => _sortAscending;

  Future<void> setProfileSortType(ProfileSortType value) async {
    if (_profileSortType == value) return;
    _profileSortType = value;
    await _prefs?.setInt('profileSortType', value.index);
    notifyListeners();
  }

  bool _useWaterfallLayout = true;
  bool get useWaterfallLayout => _useWaterfallLayout;

  Future<void> setUseWaterfallLayout(bool value) async {
    if (_useWaterfallLayout == value) return;
    _useWaterfallLayout = value;
    await _prefs?.setBool('useWaterfallLayout', value);
    notifyListeners();
  }

  Future<void> setSortAscending(bool value) async {
    if (_sortAscending == value) return;
    _sortAscending = value;
    await _prefs?.setBool('sortAscending', value);
    notifyListeners();
  }

  // Profile Icons
  bool _loadProfileIcons = false;
  bool get loadProfileIcons => _loadProfileIcons;

  bool _disableRefreshFlags = false;
  bool get disableRefreshFlags => _disableRefreshFlags;

  bool _useNekokoIcons = true;
  bool get useNekokoIcons => _useNekokoIcons;

  bool _redactEidFirst = true;
  bool get redactEidFirst => _redactEidFirst;

  bool _redactEidMiddle = false;
  bool get redactEidMiddle => _redactEidMiddle;

  bool _redactEidLast = true;
  bool get redactEidLast => _redactEidLast;

  bool _redactIccidFirst = true;
  bool get redactIccidFirst => _redactIccidFirst;

  bool _redactIccidMiddle = true;
  bool get redactIccidMiddle => _redactIccidMiddle;

  bool _redactIccidLast = true;
  bool get redactIccidLast => _redactIccidLast;

  NicknameRedactionMode _nicknameRedactionMode = NicknameRedactionMode.none;
  NicknameRedactionMode get nicknameRedactionMode => _nicknameRedactionMode;

  OperatorRedactionMode _operatorRedactionMode = OperatorRedactionMode.none;
  OperatorRedactionMode get operatorRedactionMode => _operatorRedactionMode;

  TagsRedactionMode _tagsRedactionMode = TagsRedactionMode.none;
  TagsRedactionMode get tagsRedactionMode => _tagsRedactionMode;

  IconRedactionMode _iconRedactionMode = IconRedactionMode.none;
  IconRedactionMode get iconRedactionMode => _iconRedactionMode;

  FlagRedactionMode _flagRedactionMode = FlagRedactionMode.none;
  FlagRedactionMode get flagRedactionMode => _flagRedactionMode;

  bool get isAnyNotificationProcessingEnabled =>
      _notifAutoSendInstall ||
      _notifDeleteWithoutSendingInstall ||
      _notifAutoSendEnable ||
      _notifDeleteWithoutSendingEnable ||
      _notifAutoSendDisable ||
      _notifDeleteWithoutSendingDisable ||
      _notifAutoSendDelete ||
      _notifDeleteWithoutSendingDelete;

  bool _enableBleConnector = true;
  bool get enableBleConnector => _enableBleConnector;

  bool _enableCcidConnector = true;
  bool get enableCcidConnector => _enableCcidConnector;

  /// The modem's own QRTR bus, which needs no USB at all.
  bool _enableQrtrConnector = false;
  bool get enableQrtrConnector => _enableQrtrConnector;

  bool _enableSeHalConnector = false;
  bool get enableSeHalConnector => _enableSeHalConnector;
  final _halBorrowedSlots = <int>{};
  bool halUseBorrowed(int slot) => _halBorrowedSlots.contains(slot);

  bool _enableOmapiConnector = true;
  bool get enableOmapiConnector => _enableOmapiConnector;

  bool _enableTmapiConnector = true;
  bool get enableTmapiConnector => _enableTmapiConnector;

  /// Experimental "liquid glass" surfaces. Off by default: the look is still
  /// being judged, and a full-screen backdrop blur costs frames on low-end
  /// handsets, so turning it on has to be a deliberate act.
  bool _enableGlassUi = false;
  bool get enableGlassUi => _enableGlassUi;

  /// How heavy the glass reads: `soft`, `normal` or `strong`. Only meaningful
  /// while [enableGlassUi] is on.
  String _glassIntensity = 'normal';
  String get glassIntensity => _glassIntensity;

  /// Let the app drop to a cheaper blur while a list is scrolling, instead of
  /// asking the GPU to re-blur every frame.
  bool _glassDegradeOnScroll = true;
  bool get glassDegradeOnScroll => _glassDegradeOnScroll;

  bool _nbridgeProviderAvailable = false;
  bool get nbridgeProviderAvailable => _nbridgeProviderAvailable;

  bool _rootDetected = false;
  bool get rootDetected => _rootDetected;

  String? _remoCardPassword;
  String? get remoCardPassword => _remoCardPassword;

  static const String _vowifiEnabledKey = 'vowifiEnabled';
  static const String _vowifiConsentVersionKey = 'vowifiConsentVersion';

  bool _vowifiEnabled = false;
  int? _vowifiConsentVersion;
  bool get vowifiAvailable => BuildCapabilities.isVowifiAvailable(
    isEsim9Build: isEsim9Build,
    isAndroid: PlatformX.isAndroid,
    isIOS: PlatformX.isIOS,
  );
  bool get vowifiEnabled => BuildCapabilities.isVowifiEnabled(
    available: vowifiAvailable,
    storedEnabled: _vowifiEnabled,
    consentVersion: _vowifiConsentVersion,
  );

  Future<void> setRemoCardPassword(String? value) async {
    final seq = ++_remoCardPasswordWriteSeq;
    final changed = _remoCardPassword != value;
    _remoCardPassword = value;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    if (value == null) {
      if (seq == _remoCardPasswordWriteSeq) {
        await prefs.remove('remoCardPassword');
      }
    } else {
      final stored = await _secureVault.protect(value);
      if (seq == _remoCardPasswordWriteSeq) {
        await prefs.setString('remoCardPassword', stored);
      }
    }
    if (changed) notifyListeners();
  }
  // Proxy Linkage Settings (Clash / FlClash / sing-box)
  bool _proxyLinkageEnabled = false;
  bool get proxyLinkageEnabled => _proxyLinkageEnabled;

  String _proxyControllerUrl = 'http://127.0.0.1:9090';
  String get proxyControllerUrl => _proxyControllerUrl;

  String? _proxySecret;
  String? get proxySecret => _proxySecret;

  String _proxyTargetGroup = 'PROXY';
  String get proxyTargetGroup => _proxyTargetGroup;

  bool _proxyAutoRestore = true;
  bool get proxyAutoRestore => _proxyAutoRestore;

  Map<String, String> _proxyCustomRules = {};
  Map<String, String> get proxyCustomRules => Map.unmodifiable(_proxyCustomRules);

  Future<void> setProxyLinkageEnabled(bool value) async {
    final changed = _proxyLinkageEnabled != value;
    _proxyLinkageEnabled = value;
    await _prefs?.setBool('proxyLinkageEnabled', value);
    if (changed) notifyListeners();
  }

  Future<void> setProxyControllerUrl(String value) async {
    final changed = _proxyControllerUrl != value;
    _proxyControllerUrl = value;
    await _prefs?.setString('proxyControllerUrl', value);
    if (changed) notifyListeners();
  }

  Future<void> setProxySecret(String? value) async {
    final seq = ++_proxySecretWriteSeq;
    final clean = value?.trim().isEmpty == true ? null : value?.trim();
    final changed = _proxySecret != clean;
    _proxySecret = clean;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    if (clean == null) {
      if (seq == _proxySecretWriteSeq) {
        await prefs.remove('proxySecret');
      }
    } else {
      final stored = await _secureVault.protect(clean);
      if (seq == _proxySecretWriteSeq) {
        await prefs.setString('proxySecret', stored);
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> setProxyTargetGroup(String value) async {
    final changed = _proxyTargetGroup != value;
    _proxyTargetGroup = value;
    await _prefs?.setString('proxyTargetGroup', value);
    if (changed) notifyListeners();
  }

  Future<void> setProxyAutoRestore(bool value) async {
    final changed = _proxyAutoRestore != value;
    _proxyAutoRestore = value;
    await _prefs?.setBool('proxyAutoRestore', value);
    if (changed) notifyListeners();
  }

  Future<void> setProxyCustomRules(Map<String, String> rules) async {
    final next = Map<String, String>.from(rules);
    if (mapEquals(_proxyCustomRules, next)) return;
    _proxyCustomRules = next;
    await _prefs?.setString('proxyCustomRules', jsonEncode(_proxyCustomRules));
    notifyListeners();
  }

  // Per-profile proxy node bindings, keyed by the displayed ICCID. An empty
  // result means "let the country resolver decide".
  String? proxyNodeForIccid(String iccid) {
    final value = _proxyCustomRules[iccid]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> setProxyNodeForIccid(String iccid, String? node) async {
    final rules = Map<String, String>.from(_proxyCustomRules);
    final clean = node?.trim();
    if (clean == null || clean.isEmpty) {
      rules.remove(iccid);
    } else {
      rules[iccid] = clean;
    }
    await setProxyCustomRules(rules);
  }
  // Mock Location Settings (Virtual Location / GPS Spoofing)
  bool _mockLocationLinkageEnabled = false;
  bool get mockLocationLinkageEnabled => _mockLocationLinkageEnabled;

  String _mockLocationMode = 'system'; // 'system' or 'shizuku'
  String get mockLocationMode => _mockLocationMode;

  bool _mockLocationAutoRestore = true;
  bool get mockLocationAutoRestore => _mockLocationAutoRestore;

  Map<String, String> _mockLocationCustomRules = {};
  Map<String, String> get mockLocationCustomRules => Map.unmodifiable(_mockLocationCustomRules);

  Future<void> setMockLocationLinkageEnabled(bool value) async {
    if (_mockLocationLinkageEnabled == value) return;
    _mockLocationLinkageEnabled = value;
    await _prefs?.setBool('mockLocationLinkageEnabled', value);
    notifyListeners();
  }

  Future<void> setMockLocationMode(String value) async {
    if (_mockLocationMode == value) return;
    _mockLocationMode = value;
    await _prefs?.setString('mockLocationMode', value);
    notifyListeners();
  }

  Future<void> setMockLocationAutoRestore(bool value) async {
    if (_mockLocationAutoRestore == value) return;
    _mockLocationAutoRestore = value;
    await _prefs?.setBool('mockLocationAutoRestore', value);
    notifyListeners();
  }

  Future<void> setMockLocationCustomRules(Map<String, String> rules) async {
    final next = Map<String, String>.from(rules);
    if (mapEquals(_mockLocationCustomRules, next)) return;
    _mockLocationCustomRules = next;
    await _prefs?.setString('mockLocationCustomRules', jsonEncode(_mockLocationCustomRules));
    notifyListeners();
  }

  // The console is opened to adjust one position and closed again; without this
  // it reopened on the first built-in template every time and the user had to
  // re-find the spot they were just at.
  String? _lastMockLocationRule;
  String? get lastMockLocationRule => _lastMockLocationRule;

  Future<void> setLastMockLocationRule(String? value) async {
    final clean = value?.trim();
    final next = clean == null || clean.isEmpty ? null : clean;
    if (_lastMockLocationRule == next) return;
    _lastMockLocationRule = next;
    if (_lastMockLocationRule == null) {
      await _prefs?.remove('lastMockLocationRule');
    } else {
      await _prefs?.setString('lastMockLocationRule', _lastMockLocationRule!);
    }
  }

  String? mockLocationForIccid(String iccid) {
    final value = _mockLocationCustomRules[iccid]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> setMockLocationForIccid(String iccid, String? locationStr) async {
    final rules = Map<String, String>.from(_mockLocationCustomRules);
    final clean = locationStr?.trim();
    if (clean == null || clean.isEmpty) {
      rules.remove(iccid);
    } else {
      rules[iccid] = clean;
    }
    await setMockLocationCustomRules(rules);
  }
  // User Location Templates
  List<LocationTemplate> _userLocationTemplates = [];
  List<LocationTemplate> get userLocationTemplates => List.unmodifiable(_userLocationTemplates);

  List<LocationTemplate> get allLocationTemplates => [
    ...LocationMappingResolver.builtInTemplates,
    ..._userLocationTemplates,
  ];

  Future<void> addUserLocationTemplate(LocationTemplate template) async {
    _userLocationTemplates = [
      ..._userLocationTemplates.where((t) => t.id != template.id),
      template,
    ];
    final encoded = jsonEncode(_userLocationTemplates.map((t) => t.toJson()).toList());
    await _prefs?.setString('userLocationTemplates', encoded);
    notifyListeners();
  }

  Future<void> deleteUserLocationTemplate(String id) async {
    _userLocationTemplates = _userLocationTemplates.where((t) => t.id != id).toList();
    final encoded = jsonEncode(_userLocationTemplates.map((t) => t.toJson()).toList());
    await _prefs?.setString('userLocationTemplates', encoded);
    notifyListeners();
  }


  // Roaming data safeguard: a foreign keep-alive eSIM can burn chargeable
  // megabytes the moment the baseband registers, so the switch state machine
  // turns mobile data off for the target subscription by default.
  bool _dataGuardEnabled = true;
  bool get dataGuardEnabled => _dataGuardEnabled;

  bool _dataGuardRestoreOnRevert = true;
  bool get dataGuardRestoreOnRevert => _dataGuardRestoreOnRevert;

  Future<void> setDataGuardEnabled(bool value) async {
    final changed = _dataGuardEnabled != value;
    _dataGuardEnabled = value;
    await _prefs?.setBool('dataGuardEnabled', value);
    if (changed) notifyListeners();
  }

  Future<void> setDataGuardRestoreOnRevert(bool value) async {
    final changed = _dataGuardRestoreOnRevert != value;
    _dataGuardRestoreOnRevert = value;
    await _prefs?.setBool('dataGuardRestoreOnRevert', value);
    if (changed) notifyListeners();
  }


  List<String> get remoCardUrls => _remoCardUrls;

  Future<void> setRemoCardUrls(List<String> values) async {
    final next = values.where((v) => v.isNotEmpty).toList();
    if (listEquals(_remoCardUrls, next)) return;
    _remoCardUrls = next;
    for (final url in _remoCardUrls) {
      await DatabaseService().saveRemoteServer(url);
    }
    notifyListeners();
  }

  Future<void> addRemoCardUrl(String value) async {
    if (value.isEmpty || _remoCardUrls.contains(value)) return;
    _remoCardUrls.add(value);
    await DatabaseService().saveRemoteServer(value);
    notifyListeners();
  }

  Future<void> removeRemoCardUrl(String value) async {
    if (_remoCardUrls.remove(value)) {
      await DatabaseService().deleteRemoteServer(value);
      notifyListeners();
    }
  }

  Future<void>? _deferredInitFuture;
  bool _needsDeferredInit = false;

  /// Full initialization (stage 1 synchronous/prefs + stage 2 hardware/DB/vault).
  Future<void> init() async {
    await initEssential();
    await ensureDeferredInit();
  }

  /// Stage 1 (pre-[runApp]): loads only flavor, package name, SharedPreferences,
  /// and variant tabs in parallel so the first frame renders immediately with
  /// the exact theme, locale, layout, and tabs without waiting on Keystore IPC,
  /// root filesystem probes, OTBridge cross-process calls, or SQLite migrations.
  Future<void> initEssential() async {
    _deferredInitFuture = null;
    _needsDeferredInit = true;

    String? variantTabsYaml;
    await Future.wait<void>([
      () async {
        try {
          final flavorJson = await rootBundle.loadString('assets/flavor.json');
          final Map<String, dynamic> data = jsonDecode(flavorJson);
          _flavorFileVariant = data['flavor']?.toString() ?? '';
        } catch (_) {
          _flavorFileVariant = '';
        }
      }(),
      () async {
        _prefs = await SharedPreferences.getInstance();
      }(),
      () async {
        try {
          _packageName = (await PackageInfo.fromPlatform()).packageName;
        } catch (e, st) { logSwallowed(_log, 'initEssential', e, st); }
      }(),
      if (!PlatformX.isWindows && !PlatformX.isLinux)
        () async {
          try {
            variantTabsYaml = await rootBundle.loadString(
              'assets/variant_tabs.yaml',
            );
          } catch (e) {
            _log.warning('Failed to load variant tabs: $e');
          }
        }(),
    ]);
    _log.info('Detected variant from flavor.json: $_flavorFileVariant');

    final themeStr = _prefs?.getString('themeMode') ?? 'system';
    _themeMode = themeStr == 'dark'
        ? ThemeMode.dark
        : (themeStr == 'light' ? ThemeMode.light : ThemeMode.system);

    final themeTypeStr = _prefs?.getString('themeType') ?? 'custom';
    _themeType = themeTypeStr == 'stock'
        ? AppThemeType.stock
        : AppThemeType.custom;
    _autoLoadProfiles = _prefs?.getBool('autoLoadProfiles') ?? true;
    _autoLoadRemoteDevices = _prefs?.getBool('autoLoadRemoteDevices') ?? false;
    _loadProfileIcons = _prefs?.getBool('loadProfileIcons_v2') ?? false;
    _useNekokoIcons = _prefs?.getBool('useNekokoIcons') ?? true;
    _disableRefreshFlags = _prefs?.getBool('disableRefreshFlags') ?? false;
    _redactEidFirst = _prefs?.getBool('redactEidFirst') ?? true;
    _redactEidMiddle = _prefs?.getBool('redactEidMiddle') ?? false;
    _redactEidLast = _prefs?.getBool('redactEidLast') ?? true;
    _redactIccidFirst = _prefs?.getBool('redactIccidFirst') ?? true;
    _redactIccidMiddle = _prefs?.getBool('redactIccidMiddle') ?? true;
    _redactIccidLast = _prefs?.getBool('redactIccidLast') ?? true;

    final nicknameRedactionIdx = _prefs?.getInt('nicknameRedactionMode');
    if (nicknameRedactionIdx != null &&
        nicknameRedactionIdx >= 0 &&
        nicknameRedactionIdx < NicknameRedactionMode.values.length) {
      _nicknameRedactionMode =
          NicknameRedactionMode.values[nicknameRedactionIdx];
    }

    final operatorRedactionIdx = _prefs?.getInt('operatorRedactionMode');
    if (operatorRedactionIdx != null &&
        operatorRedactionIdx >= 0 &&
        operatorRedactionIdx < OperatorRedactionMode.values.length) {
      _operatorRedactionMode =
          OperatorRedactionMode.values[operatorRedactionIdx];
    }

    final tagsRedactionIdx = _prefs?.getInt('tagsRedactionMode');
    if (tagsRedactionIdx != null &&
        tagsRedactionIdx >= 0 &&
        tagsRedactionIdx < TagsRedactionMode.values.length) {
      _tagsRedactionMode = TagsRedactionMode.values[tagsRedactionIdx];
    }

    final iconRedactionIdx = _prefs?.getInt('iconRedactionMode');
    if (iconRedactionIdx != null &&
        iconRedactionIdx >= 0 &&
        iconRedactionIdx < IconRedactionMode.values.length) {
      _iconRedactionMode = IconRedactionMode.values[iconRedactionIdx];
    }

    final flagRedactionIdx = _prefs?.getInt('flagRedactionMode');
    if (flagRedactionIdx != null &&
        flagRedactionIdx >= 0 &&
        flagRedactionIdx < FlagRedactionMode.values.length) {
      _flagRedactionMode = FlagRedactionMode.values[flagRedactionIdx];
    }

    // Notification preferences
    _notifAutoSendInstall = _prefs?.getBool('notifAutoSendInstall') ?? true;
    _notifAutoRemoveInstall = _prefs?.getBool('notifAutoRemoveInstall') ?? true;
    _notifAutoSendEnable = _prefs?.getBool('notifAutoSendEnable') ?? false;
    _notifAutoRemoveEnable = _prefs?.getBool('notifAutoRemoveEnable') ?? false;
    _notifAutoSendDisable = _prefs?.getBool('notifAutoSendDisable') ?? false;
    _notifAutoRemoveDisable = _prefs?.getBool('notifAutoRemoveDisable') ?? false;
    _notifAutoSendDelete = _prefs?.getBool('notifAutoSendDelete') ?? true;
    _notifAutoRemoveDelete = _prefs?.getBool('notifAutoRemoveDelete') ?? false;
    _notifProcessInitialLoad =
        _prefs?.getBool('notifProcessInitialLoad') ?? false;
    _notifProcessAfterSwitch =
        _prefs?.getBool('notifProcessAfterSwitch') ?? true;
    _notifProcessAfterDeletion =
        _prefs?.getBool('notifProcessAfterDeletion') ?? true;
    _notifProcessBeforeDownload =
        _prefs?.getBool('notifProcessBeforeDownload') ?? true;
    _notifProcessAfterInstall =
        _prefs?.getBool('notifProcessAfterInstall') ?? true;

    _notifDeleteWithoutSendingInstall =
        _prefs?.getBool('notifDeleteWithoutSendingInstall') ?? false;
    _notifDeleteWithoutSendingEnable =
        _prefs?.getBool('notifDeleteWithoutSendingEnable') ?? true;
    _notifDeleteWithoutSendingDisable =
        _prefs?.getBool('notifDeleteWithoutSendingDisable') ?? true;
    _notifDeleteWithoutSendingDelete =
        _prefs?.getBool('notifDeleteWithoutSendingDelete') ?? false;
    _sizeUnit =
        _prefs?.getString('sizeUnit') ?? "settings_item_unit_adaptive_si";
    _mss = _prefs?.getInt('mss') ?? 233;
    _developerModeEnabled = _prefs?.getBool('developerModeEnabled') ?? false;
    _showLogConsole = _prefs?.getBool('showLogConsole') ?? false;
    _decodeAsn1 = _prefs?.getBool('decodeAsn1') ?? false;
    _enableApduLogging = _prefs?.getBool('enableApduLogging') ?? false;
    _lastSelectedReader = _prefs?.getString('lastSelectedReader');
    _forceDeviceDropdown = _prefs?.getBool('forceDeviceDropdown') ?? false;
    _enableNekokoStats = _prefs?.getBool('enableNekokoStats') ?? false;
    _estimateProfileSize = _prefs?.getBool('estimateProfileSize') ?? true;
    _enableProfileStatusEnhancer =
        _prefs?.getBool('enableProfileStatusEnhancer') ?? true;
    _enableScheduledNotifications =
        _prefs?.getBool('enableScheduledNotifications') ?? true;
    _enableBleConnector = _prefs?.getBool('enableBleConnector') ?? true;
    _enableCcidConnector = _prefs?.getBool('enableCcidConnector') ?? true;
    _enableQrtrConnector = _prefs?.getBool('enableQrtrConnector') ?? false;
    _enableSeHalConnector = _prefs?.getBool('enableSeHalConnector') ?? false;
    _enableGlassUi = false;
    final savedPreset = _prefs?.getString('themePreset');
    _themePreset = RoamThemePreset.fromName(savedPreset);
    _compactProfileCards = _prefs?.getBool('compactProfileCards') ?? false;
    _glassIntensity = _prefs?.getString('glassIntensity') ?? 'normal';
    _glassDegradeOnScroll = _prefs?.getBool('glassDegradeOnScroll') ?? true;
    _halBorrowedSlots
      ..clear()
      ..addAll(
        (_prefs?.getStringList('halBorrowedSlots') ?? [])
            .where((s) => s == '1' || s == '2')
            .map(int.parse),
      );
    _enableOmapiConnector = _prefs?.getBool('enableOmapiConnector') ?? true;
    _enableTmapiConnector = _prefs?.getBool('enableTmapiConnector') ?? true;
    _enableRemoteConnector = _prefs?.getBool('enableRemoteConnector') ?? false;
    _enableUpdateCheck = _prefs?.getBool('enableUpdateCheck') ?? true;
    _lastUpdateCheckAtMillis = _prefs?.getInt('lastUpdateCheckAtMillis');
    _lastUpdateCheckBuild = _prefs?.getInt('lastUpdateCheckBuild') ?? 0;
    _lastNotifiedUpdateBuild = _prefs?.getInt('lastNotifiedUpdateBuild') ?? 0;
    _dismissedUpdateBuild = _prefs?.getInt('dismissedUpdateBuild') ?? 0;
    _rspProxyMode = RspProxyConfig.modeFromString(
      _prefs?.getString('rspProxyMode'),
    );
    _rspForwardProxyProtocol = RspProxyConfig.normalizeForwardProtocol(
      _prefs?.getString('rspForwardProxyProtocol'),
    );
    _rspForwardProxyHost = _prefs?.getString('rspForwardProxyHost') ?? '';
    _rspForwardProxyPort = _prefs?.getInt('rspForwardProxyPort');
    _rspReverseProxyUrlPrefix =
        _prefs?.getString('rspReverseProxyUrlPrefix') ?? '';
    _strictSmdpTlsVerification =
        _prefs?.getBool('strictSmdpTlsVerification') ?? false;
    _gatewayAllowLanHttp = _prefs?.getBool('gatewayAllowLanHttp') ?? false;
    _locale = _prefs?.getString('locale');
    _estkMaxEids = (_prefs?.getStringList('estkMaxEids') ?? []).toSet();
    final savedAids = _prefs?.getStringList('aids');
    if (savedAids != null && savedAids.isNotEmpty) {
      if (savedAids.first.toUpperCase() == "A06573746B6D65FFFF4953442D522031") {
        unawaited(_prefs?.setStringList('aids', _aids));
      } else {
        _aids = savedAids;
      }
    }
    _vowifiEnabled = _prefs?.getBool(_vowifiEnabledKey) ?? false;
    _vowifiConsentVersion = _prefs?.getInt(_vowifiConsentVersionKey);

    final phoneFormatIdx = _prefs?.getInt('phoneFormatStrategy');
    if (phoneFormatIdx != null &&
        phoneFormatIdx >= 0 &&
        phoneFormatIdx < PhoneFormatStrategy.values.length) {
      _phoneFormatStrategy = PhoneFormatStrategy.values[phoneFormatIdx];
    }

    final sortIdx = _prefs?.getInt('profileSortType');
    if (sortIdx != null &&
        sortIdx >= 0 &&
        sortIdx < ProfileSortType.values.length) {
      _profileSortType = ProfileSortType.values[sortIdx];
    }
    _sortAscending = _prefs?.getBool('sortAscending') ?? true;
    _useWaterfallLayout = _prefs?.getBool('useWaterfallLayout') ?? true;

    final isDesktop = PlatformX.isDesktop;
    _showProfileSearch = _prefs?.getBool('showProfileSearch') ?? isDesktop;
    _showHardwareTab = _prefs?.getBool('showHardwareTab') ?? true;
    _enableBrowser =
        _prefs?.getBool('enableBrowser') ??
        _prefs?.getBool('showVariantTabs') ??
        true;

    _proxyLinkageEnabled = _prefs?.getBool('proxyLinkageEnabled') ?? false;
    _proxyControllerUrl =
        _prefs?.getString('proxyControllerUrl') ?? 'http://127.0.0.1:9090';
    _proxyTargetGroup = _prefs?.getString('proxyTargetGroup') ?? 'PROXY';
    _proxyAutoRestore = _prefs?.getBool('proxyAutoRestore') ?? true;
    _dataGuardEnabled = _prefs?.getBool('dataGuardEnabled') ?? true;
    _dataGuardRestoreOnRevert =
        _prefs?.getBool('dataGuardRestoreOnRevert') ?? true;
    final rulesJson = _prefs?.getString('proxyCustomRules');
    if (rulesJson != null) {
      try {
        final decoded = jsonDecode(rulesJson);
        if (decoded is Map) {
          _proxyCustomRules = decoded.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      } catch (e, st) { logSwallowed(_log, 'initEssential', e, st); }
    }
    _mockLocationLinkageEnabled =
        _prefs?.getBool('mockLocationLinkageEnabled') ?? false;
    _mockLocationMode = _prefs?.getString('mockLocationMode') ?? 'system';
    _mockLocationAutoRestore =
        _prefs?.getBool('mockLocationAutoRestore') ?? true;
    _lastMockLocationRule = _prefs?.getString('lastMockLocationRule');
    final locRulesJson = _prefs?.getString('mockLocationCustomRules');
    if (locRulesJson != null) {
      try {
        final decoded = jsonDecode(locRulesJson);
        if (decoded is Map) {
          _mockLocationCustomRules = decoded.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      } catch (e, st) { logSwallowed(_log, 'initEssential', e, st); }
    }
    final userTemplatesJson = _prefs?.getString('userLocationTemplates');
    if (userTemplatesJson != null) {
      try {
        final decoded = jsonDecode(userTemplatesJson);
        if (decoded is List) {
          _userLocationTemplates = decoded
              .whereType<Map>()
              .map(
                (m) => LocationTemplate.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList();
        }
      } catch (e, st) { logSwallowed(_log, 'initEssential', e, st); }
    }

    if (!vowifiEnabled) {
      _vowifiEnabled = false;
      unawaited(_prefs?.remove(_vowifiEnabledKey));
      if (!vowifiAvailable ||
          _vowifiConsentVersion != BuildCapabilities.vowifiConsentVersion) {
        _vowifiConsentVersion = null;
        unawaited(_prefs?.remove(_vowifiConsentVersionKey));
      }
    }

    if (!PlatformX.isWindows && !PlatformX.isLinux && variantTabsYaml != null) {
      try {
        final YamlMap doc = loadYaml(variantTabsYaml!);
        if (doc['variants'] != null) {
          final v = variant.isEmpty ? 'std' : variant;
          final variantConfig = doc['variants'][v];
          if (variantConfig != null && variantConfig['tabs'] != null) {
            final YamlList tabs = variantConfig['tabs'];
            _variantTabs = [];
            for (final t in tabs) {
              final String url = t['url'];
              final bool defaultEnabled = t['enabledByDefault'] ?? true;
              final bool toggleAllowed = t['toggleAllowed'] ?? false;
              bool isEnabled = defaultEnabled;
              if (toggleAllowed) {
                isEnabled =
                    _prefs?.getBool('tab_enabled_$url') ?? defaultEnabled;
              }
              _variantTabs.add(
                BrowserTabConfig(
                  title: t['title'],
                  url: url,
                  icon: t['icon'],
                  label: t['label'],
                  toggleAllowed: toggleAllowed,
                  enabledByDefault: defaultEnabled,
                  isEnabled: isEnabled,
                ),
              );
            }
          }
        }
      } catch (e) {
        _log.warning('Failed to parse variant tabs: $e');
      }
    } else {
      _variantTabs = [];
    }

    await BleManager().init();
  }

  /// Stage 2 (post-first-frame, awaited before first reader scan): performs
  /// Keystore secret decryption, Qualcomm QRTR probe, OTBridge / Root discovery,
  /// and SQLite remote server loading in parallel off the startup critical path.
  Future<void> ensureDeferredInit() {
    if (!_needsDeferredInit) return Future<void>.value();
    return _deferredInitFuture ??= _runDeferredInit();
  }

  Future<void> _runDeferredInit() async {
    try {
      final remoSeqBefore = _remoCardPasswordWriteSeq;
      final proxySeqBefore = _proxySecretWriteSeq;
      final hasExplicitQrtrPref = _prefs?.getBool('enableQrtrConnector') != null;
      final hasExplicitOmapiPref =
          _prefs?.getBool('enableOmapiConnector') != null;
      final hasExplicitTmapiPref =
          _prefs?.getBool('enableTmapiConnector') != null;
      final isNexusBuild = _packageName.endsWith('.nexus');

      String? loadedRemoPass;
      String? loadedProxySecret;
      bool qrtrSupported = _enableQrtrConnector;
      bool nextNbridgeAvailable = _nbridgeProviderAvailable;
      bool nextRootDetected = _rootDetected;
      bool otbridgeHasOmapi = false;
      bool otbridgeHasTmapi = false;
      List<String> loadedRemoUrls = _remoCardUrls;

      await Future.wait<void>([
        () async {
          try {
            loadedRemoPass = await _readProtectedSecret('remoCardPassword');
          } catch (e, st) {
            logSwallowed(_log, 'decrypt remoCardPassword', e, st);
          }
        }(),
        () async {
          try {
            loadedProxySecret = await _readProtectedSecret('proxySecret');
          } catch (e, st) {
            logSwallowed(_log, 'decrypt proxySecret', e, st);
          }
        }(),
        if (!hasExplicitQrtrPref)
          () async {
            try {
              qrtrSupported = await QrtrHost.isSupported();
            } catch (e, st) {
              logSwallowed(_log, 'QrtrHost.isSupported', e, st);
            }
          }(),
        if (PlatformX.isAndroid && !isNexusBuild)
          () async {
            final probeResults = await Future.wait<bool>([
              () async {
                try {
                  return await NBridgeService.isAvailable();
                } catch (e, st) {
                  logSwallowed(_log, 'NBridgeService.isAvailable', e, st);
                  return false;
                }
              }(),
              () async {
                try {
                  return await NBridgeService.isRooted();
                } catch (e, st) {
                  logSwallowed(_log, 'NBridgeService.isRooted', e, st);
                  return false;
                }
              }(),
            ]);
            nextNbridgeAvailable = probeResults[0];
            nextRootDetected = probeResults[1];
            if (nextNbridgeAvailable &&
                (!hasExplicitOmapiPref || !hasExplicitTmapiPref)) {
              try {
                final slots = await NBridgeService.listSlots();
                otbridgeHasOmapi = slots.any(
                  (s) => s['id']?.toString().startsWith('omapi:') == true,
                );
                otbridgeHasTmapi = slots.any(
                  (s) => s['id']?.toString().startsWith('tmapi:') == true,
                );
              } catch (error) {
                _log.warning(
                  'OTBridge discovery failed; keeping built-in reader defaults: $error',
                );
              }
            }
          }(),
        () async {
          try {
            loadedRemoUrls = await DatabaseService().getRemoteServers();
          } catch (e, st) {
            logSwallowed(_log, 'DatabaseService.getRemoteServers', e, st);
          }
        }(),
      ]);

      var changed = false;
      if (_remoCardPasswordWriteSeq == remoSeqBefore &&
          _remoCardPassword != loadedRemoPass) {
        _remoCardPassword = loadedRemoPass;
        changed = true;
      }
      if (_proxySecretWriteSeq == proxySeqBefore &&
          _proxySecret != loadedProxySecret) {
        _proxySecret = loadedProxySecret;
        changed = true;
      }
      if (!hasExplicitQrtrPref && _enableQrtrConnector != qrtrSupported) {
        _enableQrtrConnector = qrtrSupported;
        changed = true;
      }
      if (_nbridgeProviderAvailable != nextNbridgeAvailable) {
        _nbridgeProviderAvailable = nextNbridgeAvailable;
        changed = true;
      }
      if (_rootDetected != nextRootDetected) {
        _rootDetected = nextRootDetected;
        changed = true;
      }
      if (!hasExplicitOmapiPref &&
          _enableOmapiConnector != !otbridgeHasOmapi) {
        _enableOmapiConnector = !otbridgeHasOmapi;
        changed = true;
      }
      if (!hasExplicitTmapiPref &&
          _enableTmapiConnector != !otbridgeHasTmapi) {
        _enableTmapiConnector = !otbridgeHasTmapi;
        changed = true;
      }
      if (!listEquals(_remoCardUrls, loadedRemoUrls)) {
        _remoCardUrls = loadedRemoUrls;
        changed = true;
      }

      _needsDeferredInit = false;
      if (changed) {
        notifyListeners();
      }
    } catch (e, st) {
      logSwallowed(_log, 'AppSettings._runDeferredInit', e, st);
      _needsDeferredInit = false;
    } finally {
      _deferredInitFuture = null;
    }
  }

  String? getPreferredEstkAid(String readerId, String atr) {
    final key =
        'preferredEstkAid_v1_${readerId.toLowerCase()}|${atr.toUpperCase()}';
    return _prefs?.getString(key);
  }

  Future<void> setPreferredEstkAid(
    String readerId,
    String atr,
    String aid,
  ) async {
    final key =
        'preferredEstkAid_v1_${readerId.toLowerCase()}|${atr.toUpperCase()}';
    if (_prefs?.getString(key) == aid) return;
    await _prefs?.setString(key, aid);
  }

  Future<void> clearPreferredEstkAid(String readerId, String atr) async {
    final key =
        'preferredEstkAid_v1_${readerId.toLowerCase()}|${atr.toUpperCase()}';
    if (_prefs?.containsKey(key) != true) return;
    await _prefs?.remove(key);
  }

  String? getPersistedEid(String readerId) {
    final key = readerId.toLowerCase();
    final jsonStr = _prefs?.getString('persisted_reader_eids_v2');
    if (jsonStr == null) return null;
    try {
      final Map<String, dynamic> persisted = jsonDecode(jsonStr);
      return persisted[key]?.toString();
    } catch (e, st) {
      logSwallowed(_log, 'getPersistedEid', e, st);
      return null;
    }
  }

  Future<void> savePersistedEid(String readerId, String eid) async {
    final key = readerId.toLowerCase();
    if (!key.startsWith('glocalme:') && !key.startsWith('omapi:')) return;

    final jsonStr = _prefs?.getString('persisted_reader_eids_v2');
    Map<String, dynamic> persisted = {};
    if (jsonStr != null) {
      try {
        persisted = jsonDecode(jsonStr);
      } catch (e, st) { logSwallowed(_log, 'savePersistedEid', e, st); }
    }
    if (persisted[key] == eid) return;
    persisted[key] = eid;
    await _prefs?.setString('persisted_reader_eids_v2', jsonEncode(persisted));
  }

  Future<void> clearPersistedEid(String readerId) async {
    final key = readerId.toLowerCase();
    final jsonStr = _prefs?.getString('persisted_reader_eids_v2');
    if (jsonStr == null) return;
    Map<String, dynamic> persisted = {};
    try {
      persisted = jsonDecode(jsonStr);
    } catch (e, st) {
      logSwallowed(_log, 'clearPersistedEid', e, st);
      return;
    }
    final removedMain = persisted.remove(key) != null;
    final removedSe0 = persisted.remove('$key|se0') != null;
    final removedSe1 = persisted.remove('$key|se1') != null;
    if (removedMain || removedSe0 || removedSe1) {
      await _prefs?.setString('persisted_reader_eids_v2', jsonEncode(persisted));
    }
  }

  Future<void> setMss(int value) async {
    if (_mss == value) return;
    _mss = value;
    await _prefs?.setInt('mss', value);
    notifyListeners();
  }

  Future<void> setAids(List<String> value) async {
    if (listEquals(_aids, value)) return;
    _aids = value;
    await _prefs?.setStringList('aids', value);
    notifyListeners();
  }

  Future<void> setString(String key, String value) async {
    if (_prefs?.getString(key) == value) return;
    await _prefs?.setString(key, value);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    await _prefs?.setString('themeMode', value.name);
    notifyListeners();
  }

  Future<void> setThemeType(AppThemeType value) async {
    if (_themeType == value) return;
    _themeType = value;
    await _prefs?.setString('themeType', value.name);
    notifyListeners();
  }

  Future<void> setThemePreset(RoamThemePreset preset) async {
    if (_themePreset == preset && !_enableGlassUi) return;
    _themePreset = preset;
    _enableGlassUi = false;
    await _prefs?.setString('themePreset', preset.name);
    await _prefs?.setBool('enableGlassUi', false);
    notifyListeners();
  }

  Future<void> setCompactProfileCards(bool value) async {
    if (_compactProfileCards == value) return;
    _compactProfileCards = value;
    await _prefs?.setBool('compactProfileCards', value);
    notifyListeners();
  }

  Future<void> toggleDarkMode() async {
    if (_themeMode == ThemeMode.system) {
      await setThemeMode(ThemeMode.light);
    } else if (_themeMode == ThemeMode.light) {
      await setThemeMode(ThemeMode.dark);
    } else {
      await setThemeMode(ThemeMode.system);
    }
  }

  Future<void> setAutoLoadProfiles(bool value) async {
    if (_autoLoadProfiles == value) return;
    _autoLoadProfiles = value;
    await _prefs?.setBool('autoLoadProfiles', value);
    notifyListeners();
  }

  Future<void> setAutoLoadRemoteDevices(bool value) async {
    if (_autoLoadRemoteDevices == value) return;
    _autoLoadRemoteDevices = value;
    await _prefs?.setBool('autoLoadRemoteDevices', value);
    notifyListeners();
  }

  // Notification Process Setters
  Future<void> setNotifAutoSendInstall(bool value) async {
    if (_notifAutoSendInstall == value) return;
    _notifAutoSendInstall = value;
    await _prefs?.setBool('notifAutoSendInstall', value);
    notifyListeners();
  }

  Future<void> setNotifAutoRemoveInstall(bool value) async {
    if (_notifAutoRemoveInstall == value) return;
    _notifAutoRemoveInstall = value;
    await _prefs?.setBool('notifAutoRemoveInstall', value);
    notifyListeners();
  }

  Future<void> setNotifDeleteWithoutSendingInstall(bool value) async {
    if (_notifDeleteWithoutSendingInstall == value) return;
    _notifDeleteWithoutSendingInstall = value;
    await _prefs?.setBool('notifDeleteWithoutSendingInstall', value);
    notifyListeners();
  }

  Future<void> setNotifAutoSendEnable(bool value) async {
    if (_notifAutoSendEnable == value) return;
    _notifAutoSendEnable = value;
    await _prefs?.setBool('notifAutoSendEnable', value);
    notifyListeners();
  }

  Future<void> setNotifAutoRemoveEnable(bool value) async {
    if (_notifAutoRemoveEnable == value) return;
    _notifAutoRemoveEnable = value;
    await _prefs?.setBool('notifAutoRemoveEnable', value);
    notifyListeners();
  }

  Future<void> setNotifDeleteWithoutSendingEnable(bool value) async {
    if (_notifDeleteWithoutSendingEnable == value) return;
    _notifDeleteWithoutSendingEnable = value;
    await _prefs?.setBool('notifDeleteWithoutSendingEnable', value);
    notifyListeners();
  }

  Future<void> setNotifAutoSendDisable(bool value) async {
    if (_notifAutoSendDisable == value) return;
    _notifAutoSendDisable = value;
    await _prefs?.setBool('notifAutoSendDisable', value);
    notifyListeners();
  }

  Future<void> setNotifAutoRemoveDisable(bool value) async {
    if (_notifAutoRemoveDisable == value) return;
    _notifAutoRemoveDisable = value;
    await _prefs?.setBool('notifAutoRemoveDisable', value);
    notifyListeners();
  }

  Future<void> setNotifDeleteWithoutSendingDisable(bool value) async {
    if (_notifDeleteWithoutSendingDisable == value) return;
    _notifDeleteWithoutSendingDisable = value;
    await _prefs?.setBool('notifDeleteWithoutSendingDisable', value);
    notifyListeners();
  }

  Future<void> setNotifAutoSendDelete(bool value) async {
    if (_notifAutoSendDelete == value) return;
    _notifAutoSendDelete = value;
    await _prefs?.setBool('notifAutoSendDelete', value);
    notifyListeners();
  }

  Future<void> setNotifAutoRemoveDelete(bool value) async {
    if (_notifAutoRemoveDelete == value) return;
    _notifAutoRemoveDelete = value;
    await _prefs?.setBool('notifAutoRemoveDelete', value);
    notifyListeners();
  }

  Future<void> setNotifDeleteWithoutSendingDelete(bool value) async {
    if (_notifDeleteWithoutSendingDelete == value) return;
    _notifDeleteWithoutSendingDelete = value;
    await _prefs?.setBool('notifDeleteWithoutSendingDelete', value);
    notifyListeners();
  }

  Future<void> setNotifProcessInitialLoad(bool value) async {
    if (_notifProcessInitialLoad == value) return;
    _notifProcessInitialLoad = value;
    await _prefs?.setBool('notifProcessInitialLoad', value);
    notifyListeners();
  }

  Future<void> setNotifProcessAfterSwitch(bool value) async {
    if (_notifProcessAfterSwitch == value) return;
    _notifProcessAfterSwitch = value;
    await _prefs?.setBool('notifProcessAfterSwitch', value);
    notifyListeners();
  }

  Future<void> setNotifProcessAfterDeletion(bool value) async {
    if (_notifProcessAfterDeletion == value) return;
    _notifProcessAfterDeletion = value;
    await _prefs?.setBool('notifProcessAfterDeletion', value);
    notifyListeners();
  }

  Future<void> setNotifProcessBeforeDownload(bool value) async {
    if (_notifProcessBeforeDownload == value) return;
    _notifProcessBeforeDownload = value;
    await _prefs?.setBool('notifProcessBeforeDownload', value);
    notifyListeners();
  }

  Future<void> setNotifProcessAfterInstall(bool value) async {
    if (_notifProcessAfterInstall == value) return;
    _notifProcessAfterInstall = value;
    await _prefs?.setBool('notifProcessAfterInstall', value);
    notifyListeners();
  }

  Future<void> setEnableUpdateCheck(bool value) async {
    if (_enableUpdateCheck == value) return;
    _enableUpdateCheck = value;
    await _prefs?.setBool('enableUpdateCheck', value);
    notifyListeners();
  }

  Future<void> setRspProxyConfig(RspProxyConfig value) async {
    final nextProtocol = RspProxyConfig.normalizeForwardProtocol(
      value.forwardProtocol,
    );
    final nextHost = value.forwardHost.trim();
    final nextReverse = value.reverseUrlPrefix.trim();
    final changed =
        _rspProxyMode != value.mode ||
        _rspForwardProxyProtocol != nextProtocol ||
        _rspForwardProxyHost != nextHost ||
        _rspForwardProxyPort != value.forwardPort ||
        _rspReverseProxyUrlPrefix != nextReverse;
    if (!changed) return;

    _rspProxyMode = value.mode;
    _rspForwardProxyProtocol = nextProtocol;
    _rspForwardProxyHost = nextHost;
    _rspForwardProxyPort = value.forwardPort;
    _rspReverseProxyUrlPrefix = nextReverse;

    await _prefs?.setString('rspProxyMode', _rspProxyMode.name);
    await _prefs?.setString(
      'rspForwardProxyProtocol',
      _rspForwardProxyProtocol,
    );
    await _prefs?.setString('rspForwardProxyHost', _rspForwardProxyHost);
    if (_rspForwardProxyPort == null) {
      await _prefs?.remove('rspForwardProxyPort');
    } else {
      await _prefs?.setInt('rspForwardProxyPort', _rspForwardProxyPort!);
    }
    await _prefs?.setString(
      'rspReverseProxyUrlPrefix',
      _rspReverseProxyUrlPrefix,
    );
    notifyListeners();
  }

  Future<void> setSizeUnit(String value) async {
    if (_sizeUnit == value) return;
    _sizeUnit = value;
    await _prefs?.setString('sizeUnit', value);
    notifyListeners();
  }

  Future<void> setLoadProfileIcons(bool value) async {
    if (_loadProfileIcons == value) return;
    _loadProfileIcons = value;
    await _prefs?.setBool('loadProfileIcons_v2', value);
    notifyListeners();
  }

  Future<void> setDisableRefreshFlags(bool value) async {
    if (_disableRefreshFlags == value) return;
    _disableRefreshFlags = value;
    await _prefs?.setBool('disableRefreshFlags', value);
    notifyListeners();
  }

  Future<void> setDeveloperModeEnabled(bool value) async {
    if (_developerModeEnabled == value) return;
    _developerModeEnabled = value;
    await _prefs?.setBool('developerModeEnabled', value);
    notifyListeners();
  }

  bool _showLogConsole = false;
  bool get showLogConsole => _developerModeEnabled && _showLogConsole;

  Future<void> setShowLogConsole(bool value) async {
    if (_showLogConsole == value) return;
    _showLogConsole = value;
    await _prefs?.setBool('showLogConsole', value);
    notifyListeners();
  }

  bool _decodeAsn1 = false;
  bool get decodeAsn1 => _decodeAsn1; // kDebugMode ||
  Future<void> setDecodeAsn1(bool value) async {
    if (_decodeAsn1 == value) return;
    _decodeAsn1 = value;
    await _prefs?.setBool('decodeAsn1', value);
    notifyListeners();
  }

  bool _enableApduLogging = false;
  bool get enableApduLogging => kDebugMode || _enableApduLogging;
  Future<void> setEnableApduLogging(bool value) async {
    if (_enableApduLogging == value) return;
    _enableApduLogging = value;
    await _prefs?.setBool('enableApduLogging', value);
    notifyListeners();
  }

  Future<void> setLastSelectedReader(String? value) async {
    if (_lastSelectedReader == value) return;
    _lastSelectedReader = value;
    if (value == null) {
      await _prefs?.remove('lastSelectedReader');
    } else {
      await _prefs?.setString('lastSelectedReader', value);
    }
  }

  Future<void> setForceDeviceDropdown(bool value) async {
    if (_forceDeviceDropdown == value) return;
    _forceDeviceDropdown = value;
    await _prefs?.setBool('forceDeviceDropdown', value);
    notifyListeners();
  }

  Future<void> setEnableNekokoStats(bool value) async {
    if (_enableNekokoStats == value) return;
    _enableNekokoStats = value;
    await _prefs?.setBool('enableNekokoStats', value);
    notifyListeners();
  }

  Future<void> setEstimateProfileSize(bool value) async {
    if (_estimateProfileSize == value) return;
    _estimateProfileSize = value;
    await _prefs?.setBool('estimateProfileSize', value);
    notifyListeners();
  }

  Future<void> setUseNekokoIcons(bool value) async {
    if (_useNekokoIcons == value) return;
    _useNekokoIcons = value;
    await _prefs?.setBool('useNekokoIcons', value);
    notifyListeners();
  }

  Future<void> setRedactEidFirst(bool value) async {
    if (_redactEidFirst == value) return;
    _redactEidFirst = value;
    await _prefs?.setBool('redactEidFirst', value);
    notifyListeners();
  }

  Future<void> setRedactEidMiddle(bool value) async {
    if (_redactEidMiddle == value) return;
    _redactEidMiddle = value;
    await _prefs?.setBool('redactEidMiddle', value);
    notifyListeners();
  }

  Future<void> setRedactEidLast(bool value) async {
    if (_redactEidLast == value) return;
    _redactEidLast = value;
    await _prefs?.setBool('redactEidLast', value);
    notifyListeners();
  }

  Future<void> setRedactIccidFirst(bool value) async {
    if (_redactIccidFirst == value) return;
    _redactIccidFirst = value;
    await _prefs?.setBool('redactIccidFirst', value);
    notifyListeners();
  }

  Future<void> setRedactIccidMiddle(bool value) async {
    if (_redactIccidMiddle == value) return;
    _redactIccidMiddle = value;
    await _prefs?.setBool('redactIccidMiddle', value);
    notifyListeners();
  }

  Future<void> setRedactIccidLast(bool value) async {
    if (_redactIccidLast == value) return;
    _redactIccidLast = value;
    await _prefs?.setBool('redactIccidLast', value);
    notifyListeners();
  }

  Future<void> setNicknameRedactionMode(NicknameRedactionMode value) async {
    if (_nicknameRedactionMode == value) return;
    _nicknameRedactionMode = value;
    await _prefs?.setInt('nicknameRedactionMode', value.index);
    notifyListeners();
  }

  Future<void> setOperatorRedactionMode(OperatorRedactionMode value) async {
    if (_operatorRedactionMode == value) return;
    _operatorRedactionMode = value;
    await _prefs?.setInt('operatorRedactionMode', value.index);
    notifyListeners();
  }

  Future<void> setTagsRedactionMode(TagsRedactionMode value) async {
    if (_tagsRedactionMode == value) return;
    _tagsRedactionMode = value;
    await _prefs?.setInt('tagsRedactionMode', value.index);
    notifyListeners();
  }

  Future<void> setIconRedactionMode(IconRedactionMode value) async {
    if (_iconRedactionMode == value) return;
    _iconRedactionMode = value;
    await _prefs?.setInt('iconRedactionMode', value.index);
    notifyListeners();
  }

  Future<void> setFlagRedactionMode(FlagRedactionMode value) async {
    if (_flagRedactionMode == value) return;
    _flagRedactionMode = value;
    await _prefs?.setInt('flagRedactionMode', value.index);
    notifyListeners();
  }

  bool get hasNoRedactionsConfigured =>
      _redactEidFirst &&
      _redactEidMiddle &&
      _redactEidLast &&
      _redactIccidFirst &&
      _redactIccidMiddle &&
      _redactIccidLast &&
      _nicknameRedactionMode == NicknameRedactionMode.none &&
      _operatorRedactionMode == OperatorRedactionMode.none &&
      _tagsRedactionMode == TagsRedactionMode.none &&
      _iconRedactionMode == IconRedactionMode.none &&
      _flagRedactionMode == FlagRedactionMode.none;

  /// Shared display-only privacy state for profile and Wi-Fi calling pages.
  bool get isSensitiveDataMasked =>
      !_revealSensitiveProfileData && !hasNoRedactionsConfigured;

  Future<void> toggleSensitiveDataVisibility() async {
    if (_revealSensitiveProfileData) {
      setRevealSensitiveProfileData(false);
    } else if (hasNoRedactionsConfigured) {
      await applyQuickRedactionPreset();
    } else {
      setRevealSensitiveProfileData(true);
    }
  }

  Future<void> applyQuickRedactionPreset() async {
    _revealSensitiveProfileData = false;
    _redactEidFirst = true;
    _redactEidMiddle = false;
    _redactEidLast = false;
    _redactIccidFirst = true;
    _redactIccidMiddle = false;
    _redactIccidLast = false;
    _nicknameRedactionMode = NicknameRedactionMode.hideNickname;
    _operatorRedactionMode = OperatorRedactionMode.countryName;

    await _prefs?.setBool('redactEidFirst', _redactEidFirst);
    await _prefs?.setBool('redactEidMiddle', _redactEidMiddle);
    await _prefs?.setBool('redactEidLast', _redactEidLast);
    await _prefs?.setBool('redactIccidFirst', _redactIccidFirst);
    await _prefs?.setBool('redactIccidMiddle', _redactIccidMiddle);
    await _prefs?.setBool('redactIccidLast', _redactIccidLast);
    await _prefs?.setInt('nicknameRedactionMode', _nicknameRedactionMode.index);
    await _prefs?.setInt('operatorRedactionMode', _operatorRedactionMode.index);
    notifyListeners();
  }

  Future<void> disableAllRedactions() async {
    _revealSensitiveProfileData = false;
    _redactEidFirst = true;
    _redactEidMiddle = true;
    _redactEidLast = true;
    _redactIccidFirst = true;
    _redactIccidMiddle = true;
    _redactIccidLast = true;
    _nicknameRedactionMode = NicknameRedactionMode.none;
    _operatorRedactionMode = OperatorRedactionMode.none;
    _tagsRedactionMode = TagsRedactionMode.none;
    _iconRedactionMode = IconRedactionMode.none;
    _flagRedactionMode = FlagRedactionMode.none;

    await _prefs?.setBool('redactEidFirst', _redactEidFirst);
    await _prefs?.setBool('redactEidMiddle', _redactEidMiddle);
    await _prefs?.setBool('redactEidLast', _redactEidLast);
    await _prefs?.setBool('redactIccidFirst', _redactIccidFirst);
    await _prefs?.setBool('redactIccidMiddle', _redactIccidMiddle);
    await _prefs?.setBool('redactIccidLast', _redactIccidLast);
    await _prefs?.setInt('nicknameRedactionMode', _nicknameRedactionMode.index);
    await _prefs?.setInt('operatorRedactionMode', _operatorRedactionMode.index);
    await _prefs?.setInt('tagsRedactionMode', _tagsRedactionMode.index);
    await _prefs?.setInt('iconRedactionMode', _iconRedactionMode.index);
    await _prefs?.setInt('flagRedactionMode', _flagRedactionMode.index);
    notifyListeners();
  }

  void setRevealSensitiveProfileData(bool value) {
    if (_revealSensitiveProfileData == value) return;
    _revealSensitiveProfileData = value;
    notifyListeners();
  }

  void refreshUi() {
    notifyListeners();
  }

  Future<void> setEnableProfileStatusEnhancer(bool value) async {
    if (_enableProfileStatusEnhancer == value) return;
    _enableProfileStatusEnhancer = value;
    await _prefs?.setBool('enableProfileStatusEnhancer', value);
    notifyListeners();
  }

  bool _enableScheduledNotifications = true;
  bool get enableScheduledNotifications => _enableScheduledNotifications;

  Future<void> setEnableScheduledNotifications(bool value) async {
    if (_enableScheduledNotifications == value) return;
    _enableScheduledNotifications = value;
    await _prefs?.setBool('enableScheduledNotifications', value);
    notifyListeners();
  }

  // Phone Format Strategy
  PhoneFormatStrategy _phoneFormatStrategy =
      PhoneFormatStrategy.internationalAndMobile;
  PhoneFormatStrategy get phoneFormatStrategy => _phoneFormatStrategy;

  Future<void> setPhoneFormatStrategy(PhoneFormatStrategy value) async {
    if (_phoneFormatStrategy == value) return;
    _phoneFormatStrategy = value;
    await _prefs?.setInt('phoneFormatStrategy', value.index);
    notifyListeners();
  }

  List<BrowserTabConfig> _variantTabs = [];
  List<BrowserTabConfig> get variantTabs => _variantTabs;

  Future<void> setTabEnabled(String url, bool value) async {
    final index = _variantTabs.indexWhere((t) => t.url == url);
    if (index != -1) {
      if (!_variantTabs[index].toggleAllowed) return; // Not allowed
      if (_variantTabs[index].isEnabled == value) return;
      _variantTabs[index].isEnabled = value;
      await _prefs?.setBool('tab_enabled_$url', value);
      notifyListeners();
    }
  }

  String get buyPageUrl {
    const envUrl = String.fromEnvironment('BUY_PAGE_URL');
    if (envUrl.isNotEmpty) return envUrl;

    if (variant == 'esim9') {
      return 'https://9es.im/';
    }

    return 'https://n.lpa.ee/products';
  }

  Future<void> setLocale(String? value) async {
    if (_locale == value) return;
    _locale = value;
    if (value == null) {
      await _prefs?.remove('locale');
    } else {
      await _prefs?.setString('locale', value);
    }
    notifyListeners();
  }

  Future<void> setEnableBleConnector(bool value) async {
    if (_enableBleConnector == value) return;
    _enableBleConnector = value;
    await _prefs?.setBool('enableBleConnector', value);
    notifyListeners();
  }

  Future<void> setVowifiEnabled(
    bool value, {
    bool disclaimerAccepted = false,
  }) async {
    final wasEnabled = vowifiEnabled;

    if (!value || !vowifiAvailable || !disclaimerAccepted) {
      _vowifiEnabled = false;
      await _prefs?.remove(_vowifiEnabledKey);
      if (!vowifiAvailable) {
        _vowifiConsentVersion = null;
        await _prefs?.remove(_vowifiConsentVersionKey);
      }
    } else {
      _vowifiConsentVersion = BuildCapabilities.vowifiConsentVersion;
      _vowifiEnabled = true;
      await _prefs?.setInt(
        _vowifiConsentVersionKey,
        BuildCapabilities.vowifiConsentVersion,
      );
      await _prefs?.setBool(_vowifiEnabledKey, true);
    }

    if (wasEnabled != vowifiEnabled) notifyListeners();
  }

  Future<void> setEnableCcidConnector(bool value) async {
    if (_enableCcidConnector == value) return;
    _enableCcidConnector = value;
    await _prefs?.setBool('enableCcidConnector', value);
    notifyListeners();
  }

  Future<void> setEnableQrtrConnector(bool value) async {
    if (_enableQrtrConnector == value) return;
    _enableQrtrConnector = value;
    await _prefs?.setBool('enableQrtrConnector', value);
    notifyListeners();
  }

  Future<void> setEnableSeHalConnector(bool value) async {
    if (_enableSeHalConnector == value) return;
    _enableSeHalConnector = value;
    await _prefs?.setBool('enableSeHalConnector', value);
    notifyListeners();
  }

  Future<void> setEnableGlassUi(bool value) async {
    if (_enableGlassUi == value) return;
    _enableGlassUi = value;
    if (value && _themePreset != RoamThemePreset.aurora) {
      _themePreset = RoamThemePreset.aurora;
      await _prefs?.setString('themePreset', _themePreset.name);
    } else if (!value && _themePreset == RoamThemePreset.aurora) {
      _themePreset = RoamThemePreset.bento;
      await _prefs?.setString('themePreset', _themePreset.name);
    }
    await _prefs?.setBool('enableGlassUi', value);
    notifyListeners();
  }

  Future<void> setGlassIntensity(String value) async {
    if (!const {'soft', 'normal', 'strong'}.contains(value)) {
      throw ArgumentError('Unknown glass intensity: $value');
    }
    if (_glassIntensity == value) return;
    _glassIntensity = value;
    await _prefs?.setString('glassIntensity', value);
    notifyListeners();
  }

  Future<void> setGlassDegradeOnScroll(bool value) async {
    if (_glassDegradeOnScroll == value) return;
    _glassDegradeOnScroll = value;
    await _prefs?.setBool('glassDegradeOnScroll', value);
    notifyListeners();
  }

  Future<void> setHalUseBorrowed(int slot, bool value) async {
    if (slot < 1 || slot > 2) throw ArgumentError('Invalid SIM slot');
    final changed = value
        ? _halBorrowedSlots.add(slot)
        : _halBorrowedSlots.remove(slot);
    if (!changed) return;
    await _prefs?.setStringList(
      'halBorrowedSlots',
      _halBorrowedSlots.map((s) => '$s').toList(),
    );
    notifyListeners();
  }

  Future<void> setEnableOmapiConnector(bool value) async {
    if (_enableOmapiConnector == value) return;
    _enableOmapiConnector = value;
    await _prefs?.setBool('enableOmapiConnector', value);
    notifyListeners();
  }

  Future<void> setEnableTmapiConnector(bool value) async {
    if (_enableTmapiConnector == value) return;
    _enableTmapiConnector = value;
    await _prefs?.setBool('enableTmapiConnector', value);
    notifyListeners();
  }

  bool _enableRemoteConnector = false;
  bool get enableRemoteConnector => _enableRemoteConnector;

  Future<void> setEnableRemoteConnector(bool value) async {
    if (_enableRemoteConnector == value) return;
    _enableRemoteConnector = value;
    await _prefs?.setBool('enableRemoteConnector', value);
    notifyListeners();
  }

  // IMEI/TAC for profile downloads
  Uint8List? _cachedImei;
  Uint8List? _cachedTac;

  bool get sendFullImei => _prefs?.getBool('deviceImeiSendFull') ?? false;

  String? get imeiString {
    final hex = _prefs?.getString('deviceImei');
    return hex;
  }

  Future<void> setImeiString(String? value) async {
    if (value == null || value.trim().isEmpty) {
      await _prefs?.remove('deviceImei');
      await _prefs?.remove('deviceImeiSendFull');
      _cachedImei = null;
      _cachedTac = null;
    } else {
      final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
      final imei = storedImeiBytesFromDigits(value);
      final stored = imei
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      await _prefs?.setString('deviceImei', stored);
      await _prefs?.setBool('deviceImeiSendFull', digits.length == 15);
      _cachedImei = null;
      _cachedTac = null;
    }
    notifyListeners();
  }

  /// Gets or generates a persistent IMEI (8 bytes / 16 digits) for profile downloads.
  /// The default generated TAC is 35383741.
  Future<Uint8List> getImei() async {
    if (_cachedImei != null) return _cachedImei!;

    final stored = _prefs?.getString('deviceImei');
    bool isValid = false;
    if (stored != null && stored.length == 16) {
      // BCD validation: exactly 16 digits [0-9]
      if (RegExp(r'^[0-9]{16}$').hasMatch(stored)) {
        isValid = true;
        try {
          _cachedImei = Uint8List.fromList(
            List.generate(
              8,
              (i) => int.parse(stored.substring(i * 2, i * 2 + 2), radix: 16),
            ),
          );
          _cachedTac = _cachedImei!.sublist(0, 4);
          return _cachedImei!;
        } catch (e) {
          _log.warning('Failed to parse stored IMEI: $e');
          isValid = false;
        }
      }
    }

    if (stored != null && !isValid) {
      _log.warning(
        'Stored IMEI "$stored" is invalid (not exactly 16 digits). Regenerating...',
      );
    }

    // Generate new IMEI
    _cachedImei = await _generateImei();
    _cachedTac = _cachedImei!.sublist(0, 4);

    // Save to preferences
    final hex = _cachedImei!
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    await _prefs?.setString('deviceImei', hex);

    _log.info('Generated new IMEI: $hex');
    return _cachedImei!;
  }

  /// Gets the TAC (first 4 bytes of IMEI)
  Future<Uint8List> getTac() async {
    if (_cachedTac != null) return _cachedTac!;
    await getImei(); // This will populate _cachedTac
    return _cachedTac!;
  }

  Future<String> getDisplayedImeiDigits() async {
    final digits = imeiDigitsFromStoredBytes(await getImei());
    return sendFullImei ? digits : digits.substring(0, 8);
  }

  Future<Uint8List?> getDeviceInfoImei() async {
    if (!sendFullImei) return null;
    return encodeDeviceInfoImei(await getImei());
  }

  Future<Uint8List> _generateImei() async {
    // Generate a truly random seed if we don't have a device ID yet
    int seed = DateTime.now().microsecondsSinceEpoch;

    try {
      final deviceId = _prefs?.getString('deviceId');
      if (deviceId != null) {
        seed = deviceId.hashCode;
      } else {
        final newDeviceId = DateTime.now().microsecondsSinceEpoch.toString();
        await _prefs?.setString('deviceId', newDeviceId);
        seed = newDeviceId.hashCode;
      }
    } catch (e, st) { logSwallowed(_log, '_generateImei', e, st); }

    final random = Random(seed);

    return storedImeiBytesFromDigits(defaultDeviceTac, random: random);
  }

  Set<String> _estkMaxEids = {};
  bool isEstkMax(String? eid) {
    if (eid == null) return false;
    return _estkMaxEids.contains(eid.toUpperCase());
  }

  Future<void> markAsEstkMax(String eid) async {
    final upper = eid.toUpperCase();
    if (_estkMaxEids.add(upper)) {
      await _prefs?.setStringList('estkMaxEids', _estkMaxEids.toList());
      notifyListeners();
    }
  }

  /// Compact signature of fields that affect [ProfilesScreen] filtering,
  /// sorting, and search text redaction.
  Object get profileFilterSignature => Object.hash(
    _profileSortType,
    _sortAscending,
    _revealSensitiveProfileData,
    _redactIccidFirst,
    _redactIccidMiddle,
    _redactIccidLast,
    _nicknameRedactionMode,
    _operatorRedactionMode,
    _tagsRedactionMode,
  );

  /// Compact signature of all fields rendered by [ProfilesScreen] so unrelated
  /// settings changes never rebuild the 7,900-line home screen.
  Object get profilesScreenUiSignature => Object.hashAll([
    profileFilterSignature,
    _redactEidFirst,
    _redactEidMiddle,
    _redactEidLast,
    _iconRedactionMode,
    _flagRedactionMode,
    _compactProfileCards,
    _useWaterfallLayout,
    _showProfileSearch,
    _forceDeviceDropdown,
    _sizeUnit,
    _estimateProfileSize,
    _loadProfileIcons,
    _useNekokoIcons,
    _phoneFormatStrategy,
    _developerModeEnabled,
    showLogConsole,
    _isOnline,
    _enableGlassUi,
    _enableBleConnector,
    _enableCcidConnector,
    _enableQrtrConnector,
    _enableSeHalConnector,
    _enableOmapiConnector,
    _enableTmapiConnector,
    _enableRemoteConnector,
    _enableScheduledNotifications,
    Object.hashAll(_remoCardUrls),
    Object.hashAll(
      _proxyCustomRules.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(
      _mockLocationCustomRules.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(_estkMaxEids),
  ]);

  /// Compact signature of fields that affect [MainTabScreen] tab bar entries.
  Object get mainTabSignature => Object.hash(
    vowifiEnabled,
    _enableBrowser,
    _isOnline,
    _showHardwareTab,
    Object.hashAll(_variantTabs.map((t) => Object.hash(t.url, t.isEnabled))),
  );
}
