// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get addBluetoothReader => '添加蓝牙读卡器';

  @override
  String get bluetoothSetupFailed => '无法配置蓝牙读卡器。请确认蓝牙已开启且读卡器在附近后重试。';

  @override
  String get networkStatusTab => '网络状态';

  @override
  String get networkStatusTitle => '网络注册状态';

  @override
  String get networkStatusSubtitle => '仅在本机读取 Android 订阅与无线电状态';

  @override
  String get networkStatusPrivacy =>
      '此页面仅在本机读取 Android 订阅与无线电状态；不会读取短信、修改 eSIM 配置，也不会上传这些状态。';

  @override
  String get networkStatusPermissionRequired => '需要电话状态权限';

  @override
  String get networkStatusPermissionMessage =>
      '授予电话状态权限后，应用才能读取 Android 活动订阅、网络注册及信号状态。本页不读取短信或配置文件内容。';

  @override
  String get networkStatusGrantPermission => '授予电话状态权限';

  @override
  String get networkStatusNoSubscriptions =>
      'Android 未报告活动订阅。仅通过 OMAPI 暴露的可插拔 eUICC 可能不会显示在这里。';

  @override
  String get networkStatusUnavailable => 'Android 无法在此设备上提供订阅状态。';

  @override
  String get networkStatusUnsupported => '实时状态需要 Android 12 或更高版本及可用的电话订阅服务。';

  @override
  String get networkStatusSubscription => '订阅';

  @override
  String get networkStatusCarrier => '运营商';

  @override
  String networkStatusSlot(int slot) {
    return 'SIM 卡槽 $slot';
  }

  @override
  String get networkStatusVoiceRegistration => '语音注册状态';

  @override
  String get networkStatusInService => '已注册';

  @override
  String get networkStatusOutOfService => '未注册';

  @override
  String get networkStatusEmergencyOnly => '仅限紧急呼叫';

  @override
  String get networkStatusRadioOff => '无线电已关闭';

  @override
  String get networkStatusRoaming => '漫游';

  @override
  String get networkStatusSignal => '信号';

  @override
  String get networkStatusYes => '是';

  @override
  String get networkStatusNo => '否';

  @override
  String get networkStatusWaiting => '正在等待 Android 电话状态…';

  @override
  String get networkStatusLimits =>
      'dBm 是 Android 报告的有效小区信号读数；语音已注册不代表短信一定能送达。';

  @override
  String get wfcTitle => 'Wi-Fi 通话';

  @override
  String get wfcSubtitle => '按订阅控制手机自身的 IMS 开关';

  @override
  String get wfcRootRequired => 'Wi-Fi 通话需要 root：平台 setter 是签名级权限，因此这里直接写订阅表。';

  @override
  String get wfcModeWifiOnly => '仅 Wi-Fi';

  @override
  String get wfcModeCellularPreferred => '蜂窝优先';

  @override
  String get wfcModeWifiPreferred => 'Wi-Fi 优先';

  @override
  String get wfcModeUnknown => '未知';

  @override
  String get wfcEnabled => '已开启';

  @override
  String get wfcRoamingEnabled => '漫游';

  @override
  String get wfcReloadHint => '运行中的 IMS 栈会沿用旧值，直到它重新读取。重载会重启一次射频。';

  @override
  String get wfcReload => '重载 IMS';

  @override
  String get wfcReloaded => 'IMS 已重载';

  @override
  String get wfcWriteFailed => '订阅表拒绝了这次修改。';

  @override
  String get wfcNoSubscription => '当前读卡器没有可用的订阅。';

  @override
  String get smsRelayTab => '短信转发';

  @override
  String get locationConsoleTab => '虚拟定位';

  @override
  String get proxyConsoleTab => '代理';

  @override
  String get smsRelayTitle => '短信转发';

  @override
  String get smsRelaySubtitle => '将收到的短信转发到你配置的 HTTPS Webhook 或 Telegram 目的地。';

  @override
  String get smsRelayPrivacy =>
      '启用后，发送者、完整短信正文（可能含验证码）及可用的卡槽、订阅 ID、运营商信息会发送到所选 HTTPS Webhook 或 Telegram 会话。群组和频道成员可能看到这些消息。本应用不保存短信正文，也不写入日志；只配置你本人控制的目的地。';

  @override
  String get smsRelayUnavailable =>
      '短信转发只包含在 eSIM-RoamPilot Android APK 中；此版本不能接收短信。';

  @override
  String get smsRelayPermissionRequired => '需要接收短信权限';

  @override
  String get smsRelayPermissionHelp =>
      '需要 RECEIVE_SMS 才能接收 Android 投递的入站短信。本应用不请求读取短信历史或发送短信的权限。';

  @override
  String get smsRelayGrantPermission => '授予短信权限';

  @override
  String get smsRelayForwardingEnabled => '转发收到的短信';

  @override
  String get smsRelayDestination => '投递目标';

  @override
  String get smsRelayWebhook => 'HTTPS Webhook';

  @override
  String get smsRelayTelegram => 'Telegram Bot';

  @override
  String get smsRelayTelegramSetupHelp =>
      '通过 @BotFather 创建专用 Bot。私聊可发送 /start 后点“查找私聊”。群组或频道请添加有发消息权限的 Bot，手动填写负数 Chat ID，核对并测试后再开启。远控共用此 Chat ID：选择群组/频道后私聊远控暂停，改回私聊目的地恢复；群内控制仍被禁止。查找使用 getUpdates，不能同时配置 Bot Webhook。';

  @override
  String get smsRelayBotToken => 'Telegram Bot Token';

  @override
  String get smsRelayTelegramTokenStored =>
      'Telegram Bot Token 已使用 Android Keystore 加密保存。';

  @override
  String get smsRelayPrivateChat => 'Telegram 目的地 Chat ID（群组/频道为负数）';

  @override
  String get smsRelayFindPrivateChat => '查找私聊';

  @override
  String get smsRelayConfirmPrivateChat => '确认 Telegram 目的地';

  @override
  String smsRelayDiscoveredPrivateChat(String displayName, String chatId) {
    return '发现账号 $displayName（Chat ID $chatId）。请确认这是你自己的账号；短信正文会转发到此处。';
  }

  @override
  String get smsRelayUsePrivateChat => '使用此私聊';

  @override
  String get smsRelayPrivateChatNotFound =>
      '没有找到待处理的私聊 /start 消息。请打开 Bot 发送 /start 后重试。';

  @override
  String get smsRelayInvalidPrivateChat =>
      '请填写非零数字 Chat ID，或先查找私聊；群组和频道使用负数 ID。';

  @override
  String get smsRelayBotTokenRequired => '保存前请输入 Telegram Bot Token。';

  @override
  String get smsRelayTelegramRequestFailed =>
      'Telegram 请求失败。请检查 Token、网络、目的地 Chat ID 及 Bot 发消息权限。';

  @override
  String get smsRelayTestTelegram => '发送测试消息';

  @override
  String get smsRelayTelegramTestSent => 'Telegram 测试消息已发送。';

  @override
  String get smsRelayEndpoint => 'HTTPS Webhook 地址';

  @override
  String get smsRelayEndpointHint => 'https://your-server.example/api/sms';

  @override
  String get smsRelayToken => 'Bearer Token';

  @override
  String get smsRelayTokenHint => '留空表示保留已保存的 Token';

  @override
  String get smsRelayTokenStored => 'Bearer Token 使用 Android Keystore 加密保存。';

  @override
  String get smsRelayInvalidEndpoint =>
      '请输入带主机名的绝对 HTTPS URL；URL 中不能包含用户名、密码或片段。';

  @override
  String get smsRelayTokenRequired => '保存前请输入 Bearer Token。';

  @override
  String get smsRelaySettingsFailed => '无法读取或保存短信转发设置。';

  @override
  String get smsRelaySaved => '短信转发设置已保存。';

  @override
  String get smsRelayClearToken => '删除已保存的凭据？';

  @override
  String get smsRelayClearTokenConfirm =>
      '这会删除 Webhook 与 Telegram Bot Token，并关闭短信转发。';

  @override
  String get smsRelayForgetToken => '删除凭据';

  @override
  String get smsRelaySave => '保存';

  @override
  String get smsRelayPermissionDenied => '短信权限已拒绝。请在应用设置中授予权限后再启用转发。';

  @override
  String get smsRelayNoDelivery => '尚未转发过短信。';

  @override
  String smsRelayDeliveryFailed(String error) {
    return '上次投递失败（$error）。不会自动重试。';
  }

  @override
  String smsRelayLastDelivery(String time) {
    return '最近一次成功投递：$time';
  }

  @override
  String get settingsTitle => '设置';

  @override
  String get displaySettings => '显示设置';

  @override
  String get appearance => '外观';

  @override
  String get appearanceSubtitle => '自定义主题、布局和显示偏好';

  @override
  String get darkMode => '深色模式';

  @override
  String get themeStyle => '主题样式';

  @override
  String get themeStyleSubtitle => '在自定义和 MD3 样式之间选择';

  @override
  String get customDesign => 'Nekoko 样式';

  @override
  String get stockMD3 => '原生 MD3';

  @override
  String get waterfallLayout => '瀑布流布局';

  @override
  String get waterfallLayoutSubtitle => '在宽屏上使用砖块式布局';

  @override
  String get system => '跟随系统';

  @override
  String get light => '浅色';

  @override
  String get dark => '深色';

  @override
  String get language => '语言';

  @override
  String get systemLanguage => '系统语言';

  @override
  String get general => '通用';

  @override
  String get ui => '用户界面';

  @override
  String get autoLoadProfiles => '自动加载配置';

  @override
  String get autoLoadProfilesSubtitle => '选择读卡器时自动加载卡内配置';

  @override
  String get loadProfileIcons => '加载配置图标';

  @override
  String get loadProfileIconsSubtitle => '从eUICC读取图标（较慢）';

  @override
  String get useNekokoIcons => '使用 Nekoko Cloud 图标';

  @override
  String get useNekokoIconsSubtitle => '从 Nekoko 获取运营商图标';

  @override
  String get forceDeviceDropdown => '强制从下拉菜单选择设备';

  @override
  String get forceDeviceDropdownSubtitle => '始终使用下拉菜单选择设备';

  @override
  String get sizeDisplayUnit => '容量显示单位';

  @override
  String get sizeDisplayUnitSubtitle => '存储容量的显示格式';

  @override
  String get phoneFormat => '电话号码格式';

  @override
  String get phoneFormatSubtitle => '显示电话号码的格式';

  @override
  String get notifications => '通知';

  @override
  String get notificationSettings => '通知设置';

  @override
  String get notificationSettingsSubtitle => '配置自动处理和清理';

  @override
  String get notificationHistory => '通知历史';

  @override
  String get notificationHistorySubtitle => '查找、管理和重发已发送的通知';

  @override
  String get tagsAndReminders => '标签与提醒';

  @override
  String get tagManager => '标签管理';

  @override
  String get tagManagerSubtitle => '创建和编辑配置标签';

  @override
  String get tagReminders => '标签提醒';

  @override
  String get tagRemindersSubtitle => '基于日期标签的定时通知';

  @override
  String get manageTagsAndReminders => '管理标签与提醒';

  @override
  String get manageTagsAndRemindersSubtitle => '配置标签、权限和测试警报';

  @override
  String get viewScheduledReminders => '查看已安排的提醒';

  @override
  String get viewScheduledRemindersSubtitle => '管理即将到来的标签通知';

  @override
  String get connectivity => '连接';

  @override
  String get remoteReaders => '远程读卡器';

  @override
  String get remoteReadersSubtitle => '配置 RemoCard 配件应用';

  @override
  String get enableBle => '蓝牙连接器';

  @override
  String get enableBleSubtitle => '启用扫描和连接蓝牙读卡器';

  @override
  String get enableCcid => 'USB CCID 连接器';

  @override
  String get enableCcidSubtitle => '启用 USB 智能卡读卡器 (CCID)';

  @override
  String get enableOmapi => 'OMAPI 连接器';

  @override
  String get enableOmapiSubtitle => '通过 OMAPI 启用内置 eUICC 访问';

  @override
  String get enableTmapi => 'Telephony API 连接器';

  @override
  String get enableTmapiSubtitle => '通过 Telephony API API 启用特权访问';

  @override
  String get readerTypes => '读卡器类型';

  @override
  String get readerTypesSubtitle => '管理已启用的读卡器类型（CCID、蓝牙、远程等）';

  @override
  String get enabledReaderTypes => '已启用的读卡器类型';

  @override
  String get enabledReaderTypesSubtitle => '控制应用中可用的读卡器类型';

  @override
  String get remoteReaderSettings => '远程读卡器设置';

  @override
  String get remoteReaderSettingsSubtitle => '配置远程读卡器服务器和连接';

  @override
  String get ccidReaderTitle => 'CCID（USB/PC/SC）';

  @override
  String get ccidReaderSubtitle => 'USB智能卡读卡器和PC/SC设备';

  @override
  String get bluetoothReaderTitle => '蓝牙';

  @override
  String get bluetoothReaderSubtitle => '蓝牙LE智能卡读卡器和写卡器';

  @override
  String get remoteReadersTitle => '远程读卡器';

  @override
  String get remoteReadersConnectorSubtitle => '网络连接的远程智能卡读卡器';

  @override
  String get omapiReaderTitle => 'OMAPI';

  @override
  String get omapiReaderSubtitle => '通过Open Mobile API的内置SIM卡槽';

  @override
  String get tmapiReaderTitle => '系统电话通道 (TMAPI)';

  @override
  String get tmapiReaderSubtitle => '通过Telephony API的内置eSIM';

  @override
  String get remoteServerConfiguration => '远程服务器配置';

  @override
  String get remoteServerConfigurationSubtitle => '管理远程读卡器服务器和连接设置';

  @override
  String get enableBrowser => '启用浏览器';

  @override
  String get enableBrowserSubtitle => '在主屏幕显示商店、购买或帮助等额外标签';

  @override
  String get transport => '传输';

  @override
  String get disableRefreshFlags => '禁用刷新标志';

  @override
  String get disableRefreshFlagsSubtitle => '不适用于外部读卡器';

  @override
  String get apduMaxSegmentSize => 'APDU 最大分段大小';

  @override
  String get apduMaxSegmentSizeSubtitle => '每个 APDU 数据块的最大大小';

  @override
  String get ensureSingleChannel => '确保单通道';

  @override
  String get ensureSingleChannelSubtitle => '在打开新逻辑通道前关闭其他通道';

  @override
  String get analytics => '分析与云服务';

  @override
  String get nekokoCloud => 'Nekoko 云';

  @override
  String get nekokoCloudSubtitle => '分析安装数据以改进预测';

  @override
  String get developer => '开发者';

  @override
  String get developerMode => '开发者模式';

  @override
  String get developerModeSubtitle => '启用高级调试功能';

  @override
  String get exportDatabase => '导出数据库';

  @override
  String get exportDatabaseSubtitle => '保存本地数据库副本';

  @override
  String get openDatabaseFolder => '打开数据库文件夹';

  @override
  String get openDatabaseFolderSubtitle => '打开包含数据库文件的文件夹';

  @override
  String get decodeAsn1 => '解码 ASN.1 日志 (慢)';

  @override
  String get decodeAsn1Subtitle => '严重影响性能';

  @override
  String get viewAppLogs => '查看应用日志';

  @override
  String get viewAppLogsSubtitle => '查看收集的应用程序日志';

  @override
  String get about => '关于';

  @override
  String get version => '版本';

  @override
  String get build => '构建';

  @override
  String get checkUpdates => '检查更新';

  @override
  String get checkUpdatesSubtitle => '启动时自动检查新版本';

  @override
  String get licenses => '开源许可';

  @override
  String get licensesSubtitle => '所使用的开源库的许可信息';

  @override
  String get noUpdatesFound => '未发现更新';

  @override
  String get profilesTitle => '配置列表';

  @override
  String get switchEstkSlot => '切换 eSTK 插槽';

  @override
  String get notificationsButton => '通知';

  @override
  String get downloadProfile => '下载配置';

  @override
  String get reconnect => '重新连接';

  @override
  String get bluetoothNotConnected => '蓝牙未连接';

  @override
  String get bluetoothNotConnectedSubtitle => '请确保蓝牙已开启且设备在附近。点击连接以开始使用此设备。';

  @override
  String get bluetoothConnectionFailed => '蓝牙连接失败';

  @override
  String bluetoothConnectionFailedSubtitle(Object error) {
    return '无法连接到蓝牙设备。\n\n$error';
  }

  @override
  String get removeDevice => '移除设备';

  @override
  String get retryConnection => '连接';

  @override
  String get remoteConnectionFailed => '远程读卡器连接失败';

  @override
  String remoteConnectionFailedMessage(Object error) {
    return '确保远程服务器正在运行且可访问。\n\n$error';
  }

  @override
  String get errorBluetoothTimeout => '蓝牙操作超时。请再试一次。';

  @override
  String get errorOmapiSecurity => '安全错误：操作系统或 ARA-M 规则拒绝访问该卡片。';

  @override
  String get errorApplicationNotFound =>
      '找不到 eUICC 管理应用程序 (ISD-R)。此卡可能不是 eUICC；若刚崩溃、切卡中途退出或被其他程序占用，请切一次飞行模式或重启手机后再试。';

  @override
  String get changeSettings => '更改设置';

  @override
  String get connectCompatibleReader => '请连接兼容的读卡器以开始。';

  @override
  String get connectReaderMessageBle => '如果您有支持蓝牙的 eUICC，也可以扫描蓝牙设备。';

  @override
  String get connectReaderMessageNoBle => '请确保您的 CCID 读卡器已连接到电脑。';

  @override
  String get downloadSmartCardExtension => '下载智能卡扩展';

  @override
  String get smartCardExtensionMessage => '此浏览器需要扩展程序才能访问 USB CCID 读卡器。';

  @override
  String get scanForBluetooth => '扫描蓝牙设备';

  @override
  String get connectRemote => '连接远程设备';

  @override
  String get noCardDetected => '未检测到卡片';

  @override
  String get noCardDetectedMessage => '在此插槽中未找到可用或活动的 eUICC。';

  @override
  String get noDataLoaded => '未连接';

  @override
  String get loadProfiles => '连接';

  @override
  String get disconnect => '断开连接';

  @override
  String get disconnecting => '正在断开连接...';

  @override
  String get profilesEmpty => '卡内无配置';

  @override
  String get profilesEmptyMessage => '此 eUICC 卡是空的。';

  @override
  String get renameProfile => '重命名配置文件';

  @override
  String get nickname => '昵称';

  @override
  String get enterProfileNickname => '输入配置昵称';

  @override
  String get profileNicknameNote => '注意：标签通过“标签管理”菜单单独管理。';

  @override
  String get useProfileIcon => '使用配置图标';

  @override
  String get useProfileIconSubtitle => 'eSIM 卡自带图标';

  @override
  String get removeCustomIcon => '移除自定义图标';

  @override
  String get noRemoteIcon => '该运营商无远程图标';

  @override
  String get cancel => '取消';

  @override
  String get ok => '确定';

  @override
  String get save => '保存';

  @override
  String get delete => '删除';

  @override
  String get refresh => '刷新';

  @override
  String get initializing => '初始化中...';

  @override
  String get refreshingProfiles => '刷新配置中...';

  @override
  String get retrievingEid => '正在获取 EID 和信息...';

  @override
  String get updatingProfile => '正在更新配置...';

  @override
  String get manageIsdR => '管理 ISD-R AID';

  @override
  String get manageIsdRSubtitle => '配置 eUICC 的默认应用 ID';

  @override
  String get transportFailed => '传输失败';

  @override
  String get remoteTransportFailedMessage =>
      '已连接到远程服务器，但命令执行失败。这通常意味着远程设备暂时正忙或与卡断开连接。是否重试？';

  @override
  String get retry => '重试';

  @override
  String get scanningForReaders => '正在扫描读卡器...';

  @override
  String get switchedEstkSlot => '已切换 eSTK 插槽';

  @override
  String get scanningForUnresponsiveDevices => '正在扫描无响应设备...';

  @override
  String get resettingConnection => '正在重置连接...';

  @override
  String get connectingToReader => '正在连接到读卡器...';

  @override
  String get waitingForBluetooth => '正在等待蓝牙开启…';

  @override
  String get connectingOverBluetooth => '正在通过蓝牙连接…';

  @override
  String connectingOverBluetoothAttempt(int attempt, int total) {
    return '正在通过蓝牙连接（第 $attempt/$total 次尝试）…';
  }

  @override
  String get discoveringReaderServices => '正在发现读卡器服务…';

  @override
  String get settingUpBluetoothLink => '正在建立蓝牙通信链路…';

  @override
  String get authenticatingWithReader => '正在与读卡器进行身份认证…';

  @override
  String get initializingReader => '正在初始化读卡器…';

  @override
  String get switchingReaderToEuiccMode => '正在将读卡器切换至 eUICC 模式…';

  @override
  String get waitingForReaderRestart => '正在等待读卡器重启…';

  @override
  String get moreOptions => '更多选项';

  @override
  String get retrievingProfiles => '正在获取配置列表...';

  @override
  String get savingProfileMetadata => '正在保存配置元数据...';

  @override
  String get enablingProfile => '正在启用配置...';

  @override
  String get disablingProfile => '正在禁用配置...';

  @override
  String get deleteProfile => '删除配置';

  @override
  String deleteProfileConfirmation(Object profileName) {
    return '确定要删除配置 $profileName 吗？\n此操作无法撤销。';
  }

  @override
  String get deletingProfile => '正在删除配置...';

  @override
  String get deleting => '正在删除...';

  @override
  String get dataUsage => '流量消耗';

  @override
  String get details => '详情';

  @override
  String get rename => '重命名';

  @override
  String get changeIcon => '更改图标';

  @override
  String get manageTags => '管理标签';

  @override
  String get copyIccid => '复制 ICCID';

  @override
  String get notificationProcessingError => '通知正在处理中，无法执行操作';

  @override
  String get operationInProgressError => '操作进行中，请稍候';

  @override
  String iccidCopied(Object iccid) {
    return 'ICCID 已复制: $iccid';
  }

  @override
  String get operationRestricted => '操作受限';

  @override
  String get notificationProcessingDownloadError => '通知仍在处理中。请在下载新配置前等待处理完成。';

  @override
  String get operational => '运营级';

  @override
  String get test => '测试级';

  @override
  String get provisioning => '预置级';

  @override
  String get profileDetails => '配置详情';

  @override
  String get profileDetailsSubtitle => '来自 eUICC 该配置插槽的信息。';

  @override
  String get enabled => '已启用';

  @override
  String get disabled => '已禁用';

  @override
  String get tagsManagedSeparately => '注意：标签通过“管理标签”菜单独立管理。';

  @override
  String get changeProfileIcon => '更改配置图标';

  @override
  String get selectFromGallery => '从相册选择';

  @override
  String get nekokoOperatorIcon => 'Nekoko 运营商图标';

  @override
  String get iconFromEsim => '来自 eSIM 卡的图标';

  @override
  String updateIconFailed(Object error) {
    return '更新图标失败: $error';
  }

  @override
  String get failedToReadImage => '无法读取图片文件';

  @override
  String get failedToProcessImage => '无法处理图片';

  @override
  String get customIconSet => '自定义图标设置成功';

  @override
  String get noMccMnc => '此配置没有可用的 MCC/MNC';

  @override
  String get fetchingRemoteIcon => '正在获取远程图标...';

  @override
  String get remoteIconSaved => '远程图标已保存为自定义图标';

  @override
  String fetchRemoteIconFailed(Object error) {
    return '获取远程图标失败: $error';
  }

  @override
  String get noProfileIcon => '没有可用的配置图标';

  @override
  String get profileIconSaved => '配置图标已保存为自定义图标';

  @override
  String get customIconRemoved => '自定义图标已移除';

  @override
  String get failed => '失败';

  @override
  String euiccError(Object action) {
    return 'eUICC 在尝试 $action 配置时返回错误。';
  }

  @override
  String get dismiss => '忽略';

  @override
  String get dataPlan => '流量套餐';

  @override
  String get used => '已用';

  @override
  String get total => '总量';

  @override
  String expires(Object date) {
    return '过期时间: $date';
  }

  @override
  String get close => '关闭';

  @override
  String get server => '服务器';

  @override
  String get switchFailed => '切换失败';

  @override
  String get deviceRefreshFailed => '设备刷新失败';

  @override
  String get euiccOptions => 'eUICC 选项';

  @override
  String get euiccInfo => 'eUICC 信息';

  @override
  String get hideEid => '隐藏 EID';

  @override
  String get showEid => '显示 EID';

  @override
  String get copyEid => '复制 EID';

  @override
  String get eidCopied => 'EID 已复制到剪贴板';

  @override
  String get connectRemotes => '连接远程';

  @override
  String get configureRemotes => '配置远程';

  @override
  String get connectingToRemoteReaders => '正在后台连接远程读卡器...';

  @override
  String get noRemoteReadersFound => '未找到远程读卡器';

  @override
  String connectedRemoteReaders(Object count) {
    return '已连接 $count 个远程读卡器';
  }

  @override
  String failedToConnectRemoteReaders(Object error) {
    return '连接远程读卡器失败: $error';
  }

  @override
  String get remoteReaderPassword => '远程读卡器密码';

  @override
  String get remoteReaderPasswordSubtitle => '此远程读卡器需要密码。';

  @override
  String get password => '密码';

  @override
  String get deleteConnection => '删除连接';

  @override
  String get connect => '连接';

  @override
  String get remoteReaderConnectionFailed => '远程读卡器连接失败';

  @override
  String remoteReaderConnectionFailedSubtitle(Object error) {
    return '请确保远程服务器正在运行且可访问。\n\n$error';
  }

  @override
  String get connectReader => '连接兼容的读卡器以开始。';

  @override
  String get connectReaderSubtitleBle => '如果您有支持蓝牙的 eUICC，也可以扫描兼容的蓝牙设备。';

  @override
  String get connectReaderSubtitleCcid => '请确保您的 CCID 读卡器已连接到电脑。';

  @override
  String get downloadExtension => '下载智能卡扩展';

  @override
  String get downloadExtensionSubtitle => '在此浏览器中访问 USB CCID 读卡器需要该扩展。';

  @override
  String get cardUnsupported => '不支持该卡';

  @override
  String get cardUnsupportedSubtitle => '此卡可能不是 eUICC，或者该读卡器不支持此卡，或者正在被其他程序占用。';

  @override
  String get omapiWelcome => '好消息 — 您的设备支持 OMAPI，极有可能兼容可拆卸 eUICC 卡！';

  @override
  String get supportedDevices => '支持的设备';

  @override
  String get aboutAram => '关于 ARA-M';

  @override
  String get accessDenied => '访问被拒绝';

  @override
  String get accessDeniedSubtitle =>
      '访问此 eUICC 需要运营商权限。该卡的 ARA-M 允许列表与此应用的签名不匹配。';

  @override
  String get noCardDetectedSubtitle => '在此插槽中未找到不支持或活动的 eUICC。';

  @override
  String get noProfilesInstalled => '未安装任何配置';

  @override
  String get noProfilesInstalledSubtitle => '此 eUICC 卡是空的。';

  @override
  String get cardRefreshingTitle => '正在刷新卡片';

  @override
  String get cardRefreshingMessage => '卡片正在更新状态。此时无法检索个人资料列表。请等待几秒钟，然后重试。';

  @override
  String get useRemoteIcon => '使用远程图标';

  @override
  String get bleDisconnectedTitle => '蓝牙连接丢失';

  @override
  String get bleDisconnectedMessage => '与卡片阅读器的连接突然丢失。请确保它在附近并已开启。';

  @override
  String get cardStuckRefreshingMessage => '配置文件状态正在更改——如果卡住，请手动将SIM卡重新插入。';

  @override
  String get cardNeedsReplugTitle => '请重新插拔 SIM 卡';

  @override
  String get cardNeedsReplugMessage =>
      '卡片未交出其 eUICC 小程序，因此当前无法管理。请取出 SIM 卡后重新插入，然后再试一次。';

  @override
  String get activationCodeTitle => '激活码';

  @override
  String get activationCodeSubtitle => '扫描二维码、拖拽图片或手动输入 LPA 字符串。';

  @override
  String get fullActivationCodeLabel => '完整激活码';

  @override
  String get fullActivationCodeHint => 'LPA:1\$smdp.io\$MATCHING-ID';

  @override
  String get pasteFromClipboardTooltip => '从剪贴板粘贴';

  @override
  String get selectFromGalleryTooltip => '从相册选择';

  @override
  String get scanQrCodeTooltip => '扫描二维码';

  @override
  String get smdpAddressLabel => 'SM-DP+ 地址';

  @override
  String get smdpAddressHint => 'smdp.io';

  @override
  String get matchingIdLabel => '匹配 ID';

  @override
  String get matchingIdHint => 'ABC-123';

  @override
  String get smdpOidLabel => 'SM-DP+ OID';

  @override
  String get confirmationCodeLabel => '确认码';

  @override
  String get confirmationCodeHint => '输入确认码';

  @override
  String get continueButton => '继续';

  @override
  String get invalidLpaClipboard => '剪贴板不包含有效的 LPA 字符串。';

  @override
  String get invalidFqdnFormat => 'FQDN 格式无效';

  @override
  String get invalidMatchingIdChars => '匹配 ID 包含非法字符';

  @override
  String get invalidOidFormat => 'OID 格式无效 (例如 1.2.840...)';

  @override
  String get activationCodeRequired => '必须输入激活码';

  @override
  String get invalidLpaFormatGeneric => 'LPA 格式无效';

  @override
  String get smdpAddressRequired => '必须输入 SM-DP+ 地址';

  @override
  String get loadingNotifications => '正在加载通知...';

  @override
  String get vowifi => 'VoWiFi';

  @override
  String get vowifiSubtitle => '实验性功能；需要兼容的外置读卡器';

  @override
  String get vowifiDisclaimerTitle => '启用实验性 VoWiFi？';

  @override
  String get vowifiDisclaimerBody =>
      'VoWiFi 为实验性功能。它会直接与您的移动网络运营商通信，且仅支持兼容原始 APDU 的外置 SIM/eSIM 读卡器。运营商与读卡器的兼容性可能有所不同。';

  @override
  String get processing => '处理中...';

  @override
  String get analyzingImage => '正在分析图片...';

  @override
  String get noQrFoundInImage => '图片中未找到二维码';

  @override
  String get invalidAcInImage => '图片中包含无效的激活码';

  @override
  String get invalidAcFormatDetailed => '激活码格式无效。必须以 LPA:1\$ 开头...';

  @override
  String get downloadProfileTitle => '下载配置文件';

  @override
  String get connectingToEuicc => '正在连接 eUICC...';

  @override
  String get gettingChallenge => '正在获取 eUICC 挑战值...';

  @override
  String get authenticatingWithSmdp => '正在进行 SM-DP+ 认证...';

  @override
  String get verifyingSignatures => '正在验证 SM-DP+ 签名...';

  @override
  String get retrievingMetadata => '正在获取配置文件元数据...';

  @override
  String get preparingDownload => '正在准备下载...';

  @override
  String get preparingEuicc => '正在准备 eUICC...';

  @override
  String get fetchingProfilePackage => '正在获取配置文件包...';

  @override
  String installing(Object sent, Object total) {
    return '正在安装 ($sent / $total 字节)...';
  }

  @override
  String get finalizing => '正在完成 (更新存储信息)...';

  @override
  String get profileInstalledSuccessfully => '配置文件安装成功！';

  @override
  String get provider => '运营商';

  @override
  String get iccid => 'ICCID';

  @override
  String get plmn => 'PLMN';

  @override
  String get storage => '存储';

  @override
  String get free => '剩余';

  @override
  String get nvram => 'NVRAM';

  @override
  String get exportCertificates => '导出证书';

  @override
  String get euiccCert => 'eUICC 证书';

  @override
  String get eumCert => 'EUM 证书';

  @override
  String get enterConfirmationCode => '请输入运营商要求的确认码';

  @override
  String get confirmationCodeRequired => '确认码是必填项';

  @override
  String get download => '下载';

  @override
  String get installationSuccessful => '安装成功';

  @override
  String get installationSuccessMessage => '配置文件已成功安装到您的 eUICC。';

  @override
  String get consumed => '已用';

  @override
  String get enableProfileNow => '立即启用配置文件';

  @override
  String get done => '完成';

  @override
  String get profileEnabledSuccessfully => '配置文件启用成功';

  @override
  String get enterNewProfileName => '输入该配置文件的新名称，以便您更轻松地识别它。';

  @override
  String get profileName => '配置文件名称';

  @override
  String get profileNameHint => '例如：工作出差';

  @override
  String get profileRenamedSuccessfully => '配置文件重命名成功';

  @override
  String get downloadFailed => '下载失败';

  @override
  String get tryAgain => '重试';

  @override
  String get savedSuccessfully => '保存成功';

  @override
  String get saveCertificate => '保存证书';

  @override
  String get searchingForReaders => '正在搜索读卡器...';

  @override
  String get initializationError => '初始化错误';

  @override
  String get noReadersFound => '未找到读取器';

  @override
  String get noReadersFoundMessage => '插入兼容的读取器或扫描蓝牙设备以管理您的 eSIM 配置。';

  @override
  String get scanBle => '扫描蓝牙';

  @override
  String get reminderDetails => '提醒详情';

  @override
  String get profileNotFound => '未找到配置';

  @override
  String get resending => '正在重发...';

  @override
  String get noAddressInNotification => '通知数据中没有地址';

  @override
  String get sentSuccessfully => '发送成功';

  @override
  String get sendFailed => '发送失败';

  @override
  String get copiedCurl => 'cURL 命令已复制到剪贴板';

  @override
  String get noAddressToExport => '没有要导出的地址';

  @override
  String get noHistoryAvailable => '没有历史记录';

  @override
  String get searchByIccid => '搜索 ICCID...';

  @override
  String get resendNotification => '重发通知';

  @override
  String get exportAsCurl => '导出为 cURL';

  @override
  String get viewDetails => '查看详情';

  @override
  String get deleteEntry => '删除条目';

  @override
  String activeReminders(int count) {
    return '$count 个活动的提醒';
  }

  @override
  String get noScheduledReminders => '没有已安排的提醒';

  @override
  String get remindersAppearWhen => '当您为配置添加日期标签时，提醒会出现在这里。';

  @override
  String activeTagsCount(int count) {
    return '所有配置中共 $count 个活动标签';
  }

  @override
  String get searchTagsOrProfiles => '搜索标签或配置...';

  @override
  String get noTagsFound => '未找到标签';

  @override
  String get addTagsFromProfileMenu => '从配置编辑菜单添加标签即可在此处查看。';

  @override
  String get expired => '已过期';

  @override
  String daysLeft(int count) {
    return '剩余 $count 天';
  }

  @override
  String hoursLeft(int count) {
    return '剩余 $count 小时';
  }

  @override
  String get expiresSoon => '即将过期';

  @override
  String get soon => '即将';

  @override
  String get activeTags => '有效标签';

  @override
  String get addNewTag => '添加新标签';

  @override
  String get noTagsAssigned => '此配置未分配标签';

  @override
  String get textTagHint => '文本标签 (如: 工作, 旅行)';

  @override
  String get addDateExpiryTag => '添加日期/到期标签';

  @override
  String get addNoteOptional => '添加备注 (可选)';

  @override
  String get add => '添加';

  @override
  String get noteHint => '如: 到期时间, 10GB 等';

  @override
  String get invalidHexString => '无效的十六进制字符串';

  @override
  String get resetToDefaults => '重置为默认值';

  @override
  String get resetToDefaultsSuccess => '已重置为默认值';

  @override
  String get addAidHex => '添加 AID (十六进制)';

  @override
  String get manageAutoNotif => '管理自动通知处理';

  @override
  String get automaticProcessing => '自动处理';

  @override
  String get notifProcessingInfo =>
      '处理通知有助于同步 eUICC 与 SM-DP+ 服务器（运营商）。删除已发送的通知可保持卡片存储空间整洁。';

  @override
  String get enabling => '启用时';

  @override
  String get afterEnabling => '启用配置后';

  @override
  String get disabling => '禁用时';

  @override
  String get afterDisabling => '禁用配置后';

  @override
  String get installation => '安装时';

  @override
  String get afterDownload => '下载配置后';

  @override
  String get deletion => '删除时';

  @override
  String get afterDeletion => '删除配置后';

  @override
  String get autoSend => '自动发送';

  @override
  String get autoSendSubtitle => '自动发送到服务器';

  @override
  String get autoRemove => '自动删除';

  @override
  String get autoRemoveSubtitle => '发送后从卡片中删除';

  @override
  String get removeWithoutSending => '不发送直接删除';

  @override
  String get removeWithoutSendingSubtitle => '谨慎使用：服务器不会收到通知';

  @override
  String get permissionsActive => '权限已激活';

  @override
  String get permissionsRequired => '需要权限';

  @override
  String get appCanSendNotif => '应用可以发送系统通知';

  @override
  String get requiredForReminders => '提醒警报需要此权限';

  @override
  String get unsupportedPlatformCheck => '此平台不支持权限检查。请进行手动测试。';

  @override
  String get couldNotVerifyStatus => '无法验证状态。请手动检查设置。';

  @override
  String get testNotificationTitle => '测试通知';

  @override
  String get seconds => '秒';

  @override
  String get startTest => '开始测试';

  @override
  String get sendingNotif => '正在发送...';

  @override
  String get hostIpLabel => '主机名 / IP';

  @override
  String get portLabel => '端口';

  @override
  String get passwordOptionalLabel => '密码（可选）';

  @override
  String get configuredServers => '已配置的服务器';

  @override
  String get secureHttps => '安全 (HTTPS)';

  @override
  String get insecureHttp => '不安全 (HTTP)';

  @override
  String get urlCopied => 'URL 已复制';

  @override
  String get serverAddedSuccessfully => '服务器添加成功';

  @override
  String get authFailedCheckPassword => '身份验证失败。请检查密码。';

  @override
  String get addNewServer => '添加新服务器';

  @override
  String get autoLoadRemotes => '自动加载远程设备';

  @override
  String get autoLoadRemotesSubtitle => '应用启动时自动连接到已配置的服务器';

  @override
  String get getRemoCardGitHub => '从 GitHub 获取 RemoCard';

  @override
  String get instructions => '说明：';

  @override
  String get instruction1 => '1. 在您的安卓设备上安装 RemoCard 应用。';

  @override
  String get instruction2 => '2. 在每个 RemoCard 应用中启动服务器。';

  @override
  String get instruction3 => '3. 在此处输入 IP 地址。';

  @override
  String get instruction4 => '4. 所有远程 SIM 插槽将出现在设备列表中。';

  @override
  String get appLogsCopied => '日志已复制到剪贴板';

  @override
  String get aramInfoTitle => 'ARA-M 信息';

  @override
  String get aramInfoSubtitle => '访问规则小应用详情';

  @override
  String get whatIsAram => '什么是 ARA-M？';

  @override
  String get aramDescription =>
      '访问规则小应用 (ARA-M) 是 eUICC (eSIM) 和 SIM 卡上的一种机制，它定义了哪些应用程序被允许管理配置或执行低级操作。如果应用的哈希值不在卡片的 ARA-M 允许列表中，安卓系统将阻止访问，导致“访问被拒绝”错误。';

  @override
  String get appCertHashes => '应用证书哈希';

  @override
  String get aramHashInstruction =>
      '为了向此应用授予访问权限，您可能需要将以下 SHA-1 证书哈希添加到卡片的 ARA-M 规则中。此哈希值对您当前应用构建的证书是唯一的。';

  @override
  String get aramSigningHistoryInstruction =>
      '为兼容不同的 Android 版本，请将下方所有 SHA-1 证书哈希添加到卡片的 ARA-M 规则中。应用签名密钥升级后，不同的 Android 版本可能会校验已验证签名历史中的不同证书。';

  @override
  String get certSha1Hash => '证书 SHA-1 哈希';

  @override
  String get unavailable => '不可用';

  @override
  String get troubleshooting => '故障排除';

  @override
  String get troubleStep1 => '确保您使用了正确的读卡器。';

  @override
  String get troubleStep2 => '如果使用实体卡，请检查它是测试卡还是生产卡（生产卡通常锁定 ARA-M）。';

  @override
  String get troubleStep3 => '上述哈希值取决于您使用的是应用的调试版、正式版还是特权 (Magisk) 版。';

  @override
  String get troubleStep4 => '考虑使用可以绕过某些安卓 API 限制的特权 (Magisk) 构建版。';

  @override
  String get hashCopied => '哈希已复制到剪贴板';

  @override
  String get aidCopied => 'AID 已复制到剪贴板';

  @override
  String get lastSeen => '最后出现';

  @override
  String get unknownProvider => '未知运营商';

  @override
  String get unknownProfile => '未知配置';

  @override
  String get tags => '标签';

  @override
  String get noTags => '无标签';

  @override
  String records(int count) {
    return '$count 条记录';
  }

  @override
  String get bytes => '字节';

  @override
  String get responseCode => '响应代码';

  @override
  String get responseBody => '响应体';

  @override
  String get type => '类型';

  @override
  String profileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个配置',
      one: '1 个配置',
    );
    return '$_temp0';
  }

  @override
  String get isdrAids => 'ISD-R AID';

  @override
  String get configureDefaultAids => '配置默认应用 ID';

  @override
  String get addAidHexHint => '添加 AID (十六进制)';

  @override
  String get notificationProcessing => '通知设置';

  @override
  String get manageAutoNotification => '管理自动通知处理';

  @override
  String get notificationProcessingHelp =>
      '处理通知有助于您的 eUICC 与 SM-DP+ 服务器（运营商）之间的同步。删除已发送的通知可以保持卡存储清洁。';

  @override
  String get notificationProcessingTimings => '处理时机';

  @override
  String get notificationProcessingTimingsHelp =>
      '选择自动处理通知的时机。部分涉及安全的关键时机仅在启用开发者模式后才能关闭。';

  @override
  String get afterEnablingProfile => '启用配置后';

  @override
  String get afterDisablingProfile => '禁用配置后';

  @override
  String get afterProfileDownload => '下载配置后';

  @override
  String get afterProfileDeletion => '删除配置后';

  @override
  String get initialLoad => '初次加载';

  @override
  String get processNotificationsOnInitialLoad => '配置加载完成后处理通知';

  @override
  String get afterSwitchingProfile => '切换配置后';

  @override
  String get processNotificationsAfterSwitchingProfile => '启用或禁用配置后处理通知';

  @override
  String get beforeProfileDownload => '下载配置前';

  @override
  String get processNotificationsBeforeProfileDownload => '开始下载配置前处理通知';

  @override
  String get afterProfileInstalled => '配置安装后';

  @override
  String get processNotificationsAfterProfileInstalled => '配置安装完成后处理通知';

  @override
  String get processNotificationsAfterProfileDeletion => '删除配置后处理通知';

  @override
  String get developerModeRequiredToDisableTiming => '启用开发者模式后才能关闭此时机。';

  @override
  String get sendToServerAutomatically => '自动发送到服务器';

  @override
  String get removeFromCardAfterSending => '发送后从卡中删除';

  @override
  String get removeWithoutSendingCaution => '请谨慎使用：服务器将不会收到通知';

  @override
  String get reminderSettings => '提醒设置';

  @override
  String get appCanSendNotifications => '应用可以发送系统通知';

  @override
  String get requiredForReminderAlerts => '接收提醒通知所需';

  @override
  String get enable => '启用';

  @override
  String get permissionCheckNotSupported => '此平台不支持权限检查。请进行手动测试。';

  @override
  String get testNotification => '测试通知';

  @override
  String get notificationsDisabledMessage => '通知已禁用。请在系统设置中启用它们以接收提醒。';

  @override
  String get openSettings => '打开设置';

  @override
  String get applicationLogs => '应用日志';

  @override
  String get refreshReload => '刷新/重新加载';

  @override
  String get toggleAutoScroll => '切换自动滚动';

  @override
  String get refreshDevices => '刷新设备';

  @override
  String get scanBluetooth => '扫描蓝牙';

  @override
  String get lessThan1Kb => '< 1 KB';

  @override
  String get connectionFailed => '连接失败';

  @override
  String get downloadRemoCard => '下载 RemoCard';

  @override
  String get remoCardAndroidApp => 'Android 远程控制器应用';

  @override
  String get resentSuccessfully => '重发成功';

  @override
  String get resendFailed => '重发失败';

  @override
  String get eid => 'EID';

  @override
  String get seq => '序列号';

  @override
  String get date => '日期';

  @override
  String errorWithDetails(String error) {
    return '错误: $error';
  }

  @override
  String exportFailed(String error) {
    return '导出失败: $error';
  }

  @override
  String get sasAccreditation => 'SAS 认证';

  @override
  String get firmwareVersion => '固件版本';

  @override
  String get beeSimFirmwareAction => '更新 BeeSIM 固件';

  @override
  String get beeSimFirmwareTitle => 'BeeSIM 固件更新';

  @override
  String get beeSimFirmwareWarning =>
      'BeeSIM 有可用的固件更新。更新完成前请保持卡片供电、蓝牙连接以及应用处于打开状态。中断更新可能导致卡片暂时无法使用。';

  @override
  String get beeSimFirmwareConfirm => '更新固件';

  @override
  String get platformSupport => '平台支持';

  @override
  String get rspVersion => 'RSP 版本';

  @override
  String get bppVersion => 'BPP 版本';

  @override
  String get gpVersion => 'GlobalPlatform 版本';

  @override
  String get certInfrastructure => '证书基础结构';

  @override
  String get configuredAddresses => '已配置的地址';

  @override
  String get defaultSmdpAddress => '默认 SM-DP+';

  @override
  String get rootDsAddress => '根 SM-DS';

  @override
  String get euiccSignCi => 'eUICC 签名 CI';

  @override
  String get euiccVerifyCi => 'eUICC 验证 CI';

  @override
  String get none => '无';

  @override
  String keysCount(int count) {
    return '$count 个密钥';
  }

  @override
  String get state => '状态';

  @override
  String get profileClass => '类别';

  @override
  String get aid => 'AID';

  @override
  String get euiccSpecifications => 'eUICC 规格';

  @override
  String get sending => '正在发送...';

  @override
  String get failedToSaveTags => '保存标签失败';

  @override
  String get note => '备注';

  @override
  String get notificationDetails => '通知详情';

  @override
  String get unknown => '未知';

  @override
  String get status => '状态';

  @override
  String get sent => '已发送';

  @override
  String get pending => '待处理';

  @override
  String get notifTypeInstall => '安装';

  @override
  String get notifTypeDelete => '删除';

  @override
  String get notifTypeEnable => '启用';

  @override
  String get notifTypeDisable => '禁用';

  @override
  String get notifTypeRpmEnable => 'RPM 启用';

  @override
  String get notifTypeRpmDisable => 'RPM 禁用';

  @override
  String get notifTypeRpmDelete => 'RPM 删除';

  @override
  String get notifTypeLoadRpm => '加载 RPM';

  @override
  String confirmDeleteNotification(int seq) {
    return '您确定要删除通知 #$seq 吗？';
  }

  @override
  String get notificationRemoved => '通知已移除';

  @override
  String failedToRemove(String error) {
    return '移除失败: $error';
  }

  @override
  String get curlCopied => 'cURL 命令已提取到剪贴板';

  @override
  String failedToGenerateCurl(String error) {
    return '生成 cURL 失败: $error';
  }

  @override
  String get noNotificationAddress => '无可用通知地址';

  @override
  String get sendingNotification => '正在发送通知...';

  @override
  String get notifSentSuccessfully => '通知发送成功';

  @override
  String get failedToSendNotification => '发送通知失败';

  @override
  String errorSendingNotification(String error) {
    return '发送通知时出错: $error';
  }

  @override
  String pendingCount(int count) {
    return '$count 条待处理';
  }

  @override
  String get currentReader => '当前读取器';

  @override
  String get errorLoadingNotifications => '加载通知时出错';

  @override
  String get allCaughtUp => '您已处理完所有内容';

  @override
  String get sequence => '序列号';

  @override
  String get operation => '操作';

  @override
  String get profileNameLabel => '配置名称';

  @override
  String get failedToSend => '发送失败';

  @override
  String get onCard => '卡内';

  @override
  String get sendNotification => '发送通知';

  @override
  String get deleteNotification => '删除通知';

  @override
  String get noNotifications => '无通知';

  @override
  String get batchDownloadTitle => '批量下载';

  @override
  String get batchDownloadHint => '在此粘贴多个 LPA 代码（每行一个，最多 20 个）';

  @override
  String foundLpaCodes(int count) {
    return '找到 $count 个 LPA 代码';
  }

  @override
  String get startBatch => '开始批量任务';

  @override
  String get noLpaCodesFound => '未找到有效的 LPA 代码';

  @override
  String get insufficientSpaceStoppingBatch => '空间不足。正在停止批量下载。';

  @override
  String get exportCsv => '导出为 CSV';

  @override
  String get exportedSuccessfully => '导出成功';

  @override
  String get exportResults => '导出结果';

  @override
  String get lpa => 'LPA';

  @override
  String get smdp => 'SM-DP+';

  @override
  String get confirmationCode => '确认码';

  @override
  String get size => '大小';

  @override
  String get message => '内容';

  @override
  String get remainingSpace => '剩余空间';

  @override
  String get stopBatch => '停止批量';

  @override
  String get stopping => '正在停止...';

  @override
  String get remove => '移除';

  @override
  String get updateAvailable => '发现更新';

  @override
  String updateAvailableSubtitle(String appName, String version, String build) {
    return '$appName 的新版本已发布 (v$version b$build)。现在更新吗？';
  }

  @override
  String get updateAction => '更新';

  @override
  String get later => '稍后';

  @override
  String get changelog => '更新日志';

  @override
  String get sortBy => '排序方式';

  @override
  String get sortIccid => 'ICCID';

  @override
  String get sortCountry => '国家/地区';

  @override
  String get sortAscending => '升序';

  @override
  String get sortDescending => '降序';

  @override
  String get searchProfiles => '搜索配置...';

  @override
  String get noProfilesMatch => '没有符合搜索条件的配置。';

  @override
  String get sortDefault => '默认';

  @override
  String get sortNickname => '昵称';

  @override
  String get showProfileSearch => '显示配置搜索';

  @override
  String get showProfileSearchSubtitle => '在配置列表中显示搜索和排序栏';

  @override
  String get noReaderFound => '未找到读取器。请连接您的 eUICC 适配器。';

  @override
  String get readyToInstallProfile => '准备安装配置。';

  @override
  String get downloadHere => '在此下载';

  @override
  String get manage => '管理';

  @override
  String get buyCard => '卡片';

  @override
  String get buyData => '数据';

  @override
  String get selectDevice => '选择设备';

  @override
  String get selectReaderTitle => '选择卡片';

  @override
  String get authorizeSigning => '授权签名';

  @override
  String get signingDescription => '网站正在请求您的 eUICC 进行安全签名。';

  @override
  String get smdpAddress => 'SM-DP+ 地址';

  @override
  String get sign => '签名';

  @override
  String profilesInstalled(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 配置文件已安装',
      one: '已安装1个配置文件',
    );
    return '$_temp0';
  }

  @override
  String get estimatedDownloadSize => '预估下载大小';

  @override
  String get phoneFormatInternationalOnly => '仅 E.164 国际格式';

  @override
  String get phoneFormatInternationalAndMobile => '国际与移动格式';

  @override
  String get phoneFormatInternationalAndAll => '国际与国内格式';

  @override
  String get phoneFormatOff => '关闭';

  @override
  String get settings_item_unit_b => '字节';

  @override
  String get settings_item_unit_kb => 'kB（1,000 字节）';

  @override
  String get settings_item_unit_kib => 'kiB（1,024 字节）';

  @override
  String get settings_item_unit_adaptive_si => 'B / kB 自适应';

  @override
  String get settings_item_unit_adaptive_bi => 'B / kiB 自适应';

  @override
  String get insufficientStorageWarning => '可用空间不足，安装可能会失败。';

  @override
  String get estimateProfileSize => '估计配置文件大小';

  @override
  String get estimateProfileSizeSubtitle => '在下载前估计配置文件元数据的大小';

  @override
  String get customize => '自定义';

  @override
  String get customizeDescription => '为您的写卡器指定新的 6 位十六进制名称和密码。';

  @override
  String get customizeSuccess => '写卡器已自定义。请重新配对设备。';

  @override
  String customizeFailed(String error) {
    return '自定义写卡器失败：$error';
  }

  @override
  String get defaultPasswordWillChangeTitle => '默认密码将被更改';

  @override
  String defaultPasswordWillChangeMessage(String password) {
    return '此设备正使用默认密码连接。重命名后密码将变为 $password。请在重新连接前保存该密码。';
  }

  @override
  String get savedBleDevices => '曾连接的 BLE 设备';

  @override
  String get savedBleDevicesSubtitle => '查看保存在本设备上的设备名称和密码';

  @override
  String get savedBleDevicesDescription => '每条记录都是本地保存的 NBLESim 密码，默认密码也会被保存。';

  @override
  String get noSavedBleDevices => '没有曾连接的 BLE 设备。';

  @override
  String get deviceName => '设备名称';

  @override
  String get success => '成功';

  @override
  String get devicePasswordHint => '6 个十六进制字符或密码字符串';

  @override
  String get sixHexChars => '6 个十六进制字符';

  @override
  String get database => '数据库';

  @override
  String exportSuccess(String path) {
    return '数据库已导出到: $path';
  }

  @override
  String get importDatabase => '导入数据库';

  @override
  String get importDatabaseSubtitle => '从另一个数据库文件合并行';

  @override
  String get importDatabaseDialogTitle => '选择要导入的数据库文件';

  @override
  String get importDatabaseTitle => '导入数据库';

  @override
  String get importDatabaseContent =>
      '这将把所选数据库中的行合并到您当前的数据库。使用相同键的现有行将被覆盖。是否继续？';

  @override
  String get import => '导入';

  @override
  String get importSuccess => '数据库导入成功';

  @override
  String importFailed(String error) {
    return '导出数据库失败: $error';
  }

  @override
  String get resetDatabase => '重置数据库';

  @override
  String get resetDatabaseSubtitle => '清除所有应用数据并重启';

  @override
  String get resetDatabaseTitle => '重置应用数据库';

  @override
  String get resetDatabaseContent => '这将完全删除所有本地存储的数据、配置和日志。应用程序将关闭。您确定要继续吗？';

  @override
  String get deleteDatabase => '删除数据库';

  @override
  String resetFailed(String error) {
    return '重置数据库失败: $error';
  }

  @override
  String get deviceImei => '设备 IMEI (TAC)';

  @override
  String get deviceImeiSubtitle => '用于配置下载';

  @override
  String get editDeviceImei => '编辑设备 IMEI';

  @override
  String get editDeviceImeiInfo => '输入 16 位数 (8 字节)。标准 IMEI 以 35 开始。';

  @override
  String get imeiDigits => 'TAC 或 IMEI 数字';

  @override
  String get importAction => '导入';

  @override
  String get transferTitle => '转移 eSIM';

  @override
  String get transferAction => '转移到此设备';

  @override
  String get transferCheckingEligibility => '正在检查资格…';

  @override
  String get transferReadingSource => '正在读取源 SIM 卡…';

  @override
  String get transferContactingCarrier => '正在联系运营商…';

  @override
  String get transferIneligibleReader =>
      '此配置无法在该读卡器上转移。此处无法访问源 SIM 卡的认证（EAP-AKA）。';

  @override
  String get transferNoEntitlement => '未找到该配置的运营商转移配置。您可以手动输入 entitlement 服务器。';

  @override
  String transferSourceCarrier(String carrier) {
    return '源运营商：$carrier';
  }

  @override
  String get transferConfirmTitle => '要转移此订阅吗？';

  @override
  String get transferConfirmBody =>
      '运营商会将此订阅重新签发到此 eUICC 上。作为转移的一部分，源配置可能会被删除。';

  @override
  String get transferStart => '开始转移';

  @override
  String get transferDownloadingProfile => '正在下载已转移的配置…';

  @override
  String get transferDeleteSourceTitle => '删除源配置';

  @override
  String transferDeleteSourceBody(String iccid) {
    return '运营商要求在激活前删除源配置 $iccid。现在删除吗？';
  }

  @override
  String get transferDeleteSourceConfirm => '删除并继续';

  @override
  String get transferUserInputSubmit => '提交';

  @override
  String get transferAccept => '接受';

  @override
  String get transferReject => '拒绝';

  @override
  String get transferPendingActivation => '运营商仍在激活此订阅，稍后即可完成；您可以关闭此页面，稍后再查看。';

  @override
  String get transferDismissed => '运营商已拒绝此次转移。';

  @override
  String get transferDelayedDownload =>
      '运营商将稍后下发该配置。安装完成后，请输入已安装的 ICCID 以结束流程。';

  @override
  String get transferInstalledIccid => '已安装的 ICCID';

  @override
  String get transferSuccess => '转移完成';

  @override
  String transferFailed(String error) {
    return '转移失败：$error';
  }

  @override
  String get transferManualServerTitle => 'Entitlement 服务器（高级）';

  @override
  String get transferManualServerHint => 'https://entitlement.example.com';

  @override
  String get transferEnablingSource => '正在准备源配置…';

  @override
  String get transferClose => '关闭';

  @override
  String get transferContinue => '继续';

  @override
  String get transferSmdsDiscovering => '正在通过 SM-DS 发现配置…';

  @override
  String get transferSmdsNoProfiles => '未通过 SM-DS 发现待处理的配置。';

  @override
  String get transferSelectProfile => '选择要下载的配置';

  @override
  String get discoverProfiles => '发现配置（SM-DS）';

  @override
  String get discoveringProfiles => '正在发现配置…';

  @override
  String get discoveryNoProfiles => '未通过 SM-DS 发现待处理的配置。';

  @override
  String get transferSmdsServerTitle => 'SM-DS 服务器';

  @override
  String transferProfileOnServer(String eventId, String address) {
    return '$address 上的 $eventId';
  }

  @override
  String get downloadBusyCannotLeave => '请等待当前操作完成后再离开。';

  @override
  String get qrtrReaderTitle => '高通基带直通 (QRTR)';

  @override
  String get qrtrReaderSubtitle => '通过高通底层基带协议直连卡片（需 Shizuku 授权）';

  @override
  String get voWifiCallHistory => '通话记录';

  @override
  String get voWifiRefreshCallHistory => '刷新通话记录';

  @override
  String get voWifiKeypad => '拨号盘';

  @override
  String get voWifiAllCalls => '全部通话';

  @override
  String get voWifiMissed => '未接来电';

  @override
  String get voWifiCouldNotLoadCallHistoryPullDownToRetry => '无法加载通话记录，请下拉重试。';

  @override
  String get voWifiNoCallHistoryYet => '暂无通话记录';

  @override
  String get voWifiCompleted => '已结束';

  @override
  String get voWifiInCall => '通话中';

  @override
  String get voWifiFailed => '呼叫失败';

  @override
  String get voWifiDeclinedBusy => '已拒接 / 忙线';

  @override
  String get voWifiNotAnswered => '无人接听';

  @override
  String get voWifiInterruptedFinalStateUnknown => '连接中断 · 最终状态未知';

  @override
  String get voWifiConnecting => '正在接通';

  @override
  String get voWifiIncoming => '呼入';

  @override
  String get voWifiOutgoing => '呼出';

  @override
  String get voWifiUnknownCaller => '未知号码';

  @override
  String get voWifiDuration => '通话时长';

  @override
  String get voWifiUseNumberInDialer => '填入拨号盘';

  @override
  String get voWifiFilterMessages => '筛选短信';

  @override
  String get voWifiAll => '全部';

  @override
  String get voWifiInbox => '收件箱';

  @override
  String get voWifiSent => '已发送';

  @override
  String get voWifiUnhideToSearch => '解除隐私打码后可搜索';

  @override
  String get voWifiSearch => '搜索短信或号码';

  @override
  String get voWifiNewMessage => '新建短信';

  @override
  String get voWifiMessages => '短信箱';

  @override
  String get voWifiCouldNotLoadMessagesPullDownToRetry => '无法加载短信记录，请下拉重试。';

  @override
  String get voWifiNoConversations => '暂无短信会话';

  @override
  String get voWifiNoReceivedMessagesYet => '暂无收到的短信';

  @override
  String get voWifiNoSentMessagesYet => '暂无已发送的短信';

  @override
  String get voWifiConnectWiFiCallingAndKeepTheAppIn =>
      '连接 Wi-Fi 通话并保持后台常驻或前台在线，即可接收来电与短信。';

  @override
  String get voWifiMessageHidden => '短信内容已打码隐藏';

  @override
  String get voWifiYesterday => '昨天';

  @override
  String get voWifiConversations => '会话视图';

  @override
  String get voWifiReply => '回复';

  @override
  String get voWifiReceived => '已接收';

  @override
  String get voWifiSubmittedDeliveryUnconfirmed => '已提交至网络，送达回执未确认';

  @override
  String get voWifiSubmitting => '正在提交…';

  @override
  String get voWifiRecents => '最近通话';

  @override
  String get voWifiCall => '呼叫';

  @override
  String get voWifiDeleteDigit => '退格删除';

  @override
  String get voWifiIdle => '空闲';

  @override
  String get voWifiCalling => '正在呼叫';

  @override
  String get voWifiRinging => '正在振铃';

  @override
  String get voWifiIncomingCall => '来电呼入';

  @override
  String get voWifiEndingCall => '正在挂断';

  @override
  String get voWifiCallEnded => '通话已结束';

  @override
  String get voWifiDeclined => '已拒接';

  @override
  String get voWifiBusy => '对方忙线';

  @override
  String get voWifiSubmitted => '已提交';

  @override
  String get voWifiWiFiCalling => 'Wi-Fi 通话';

  @override
  String get voWifiDial => '拨号';

  @override
  String get voWifiBack => '返回';

  @override
  String get voWifiConnectionSettings => '连接参数设置';

  @override
  String get voWifiConnectionOverview => '连接总览';

  @override
  String get voWifiOverview => '总览';

  @override
  String get voWifiRecentCalls => '最近通话';

  @override
  String get voWifiIncomingOutgoingAndMissed => '包含呼入、呼出与未接来电';

  @override
  String get voWifiGroupedBySIMAndNumber => '按 SIM 卡与对方号码聚合会话';

  @override
  String get voWifiUSBCCIDSmartCardReader => 'USB CCID 智能卡读卡器';

  @override
  String get voWifiBluetoothSIMReader => '蓝牙 SIM 读卡器';

  @override
  String get voWifiMyNumber => '本机号码';

  @override
  String get voWifiCopied => '已复制';

  @override
  String get voWifiCopyMyNumber => '复制本机号码';

  @override
  String get voWifiTheCarrierHasNotSuppliedAPhoneNumber => '运营商未在卡片中写入本机号码';

  @override
  String get voWifiConnectionDetails => '连接详情';

  @override
  String get voWifiStoppingWiFiCalling => '正在断开 Wi-Fi 通话…';

  @override
  String get voWifiPleaseWait => '请稍候…';

  @override
  String get voWifiStopWiFiCalling => '断开 Wi-Fi 通话';

  @override
  String get voWifiConnect => '连接 Wi-Fi 通话';

  @override
  String get voWifiCarrierSettingsAreDetectedFromTheActiveSIM =>
      '已从当前激活 SIM 卡自动识别运营商参数';

  @override
  String get voWifiEPDGHostOptional => 'ePDG 服务器地址（可选）';

  @override
  String get voWifiProxyURLOptional => '代理地址 URL（可选）';

  @override
  String get voWifi127001RefersToThisIPhoneNot =>
      '127.0.0.1 指向当前手机本机；若需使用电脑上的代理，请填写该电脑的局域网 IP 地址。';

  @override
  String get voWifiIMEIOptional => '自定义 IMEI（可选）';

  @override
  String get voWifiStopWiFiCallingBeforeManagingProfilesOrChanging =>
      '管理 eSIM 卡片或切换读卡器前，请先断开 Wi-Fi 通话。';

  @override
  String get voWifiCallsUseTheIPhoneSystemCallScreenReaderSMS =>
      '语音来电支持系统通话通知与应用内接听；读卡器短信独立存储在本机加密库中，不写入系统短信。网络切换或返回前台时会自动巡检隧道并按需重连；强行结束进程会断开会话，重新打开后请手动重连。';

  @override
  String get voWifiPhoneNumber => '电话号码';

  @override
  String get voWifiCountryCodeAndNumber => '+国家区号与电话号码';

  @override
  String get voWifiHideKeyboard => '收起键盘';

  @override
  String get voWifiCalls => '语音通话';

  @override
  String get voWifiReadyForIncomingCallsSystemAnswerDecline =>
      '已就绪可接听来电 · 支持通知栏接听 / 拒接';

  @override
  String get voWifiConnectWiFiCallingToReceiveCalls => '连接 Wi-Fi 通话后即可接听来电';

  @override
  String get voWifiCallHistoryCouldNotBeSavedOnThisDevice => '无法在此设备上保存通话记录';

  @override
  String get voWifiIncomingOutgoingAndMissedCalls => '呼入、呼出与未接通话记录';

  @override
  String get voWifiAllMessages => '全部短信';

  @override
  String get voWifiYourRecentReaderMessagesWillAppearHere =>
      '最近通过读卡器收发的短信将显示在此处。';

  @override
  String get voWifiStoredOnThisDeviceSubmittedMessagesAreNotConfirmed =>
      '仅保存在本机；已提交短信不保证运营商送达回执。';

  @override
  String get voWifiMessage => '短信内容';

  @override
  String get voWifiWriteAMessage => '输入短信内容…';

  @override
  String get voWifiSending => '发送中…';

  @override
  String get voWifiSendSMS => '发送短信';

  @override
  String get voWifiTo => '收件方';

  @override
  String get voWifiFrom => '发件方';

  @override
  String get voWifiAudioConnected => '语音媒体已连通';

  @override
  String get voWifiAnswer => '接听';

  @override
  String get voWifiDecline => '拒接';

  @override
  String get voWifiHangUp => '挂断';

  @override
  String get voWifiReader => '读卡通道';

  @override
  String get voWifiReady => '已就绪';

  @override
  String get voWifiComplete => '已完成';

  @override
  String get voWifiFailed2 => '失败';

  @override
  String get voWifiInProgress => '进行中';

  @override
  String get voWifiWaiting => '等待中';

  @override
  String get voWifiWiFiCallingConnectionProgress => 'Wi-Fi 通话握手进度';

  @override
  String get voWifiCheckingConnection => '正在检查连接状态…';

  @override
  String get voWifiReadingTheActiveSIM => '正在读取激活 SIM 卡鉴权信息…';

  @override
  String get voWifiPreparingEPDGNetworkPath => '正在准备 ePDG 网络路由…';

  @override
  String get voWifiWaitingForTheFirstEPDGResponse => '正在等待 ePDG 首次响应…';

  @override
  String get voWifiWaitingForCarrierAuthentication => '正在等待运营商身份鉴权…';

  @override
  String get voWifiRespondingToCarrierIdentityRequest => '正在响应运营商身份标识请求…';

  @override
  String get voWifiProcessingSIMAKAAuthentication => '正在执行 SIM AKA 双向鉴权…';

  @override
  String get voWifiWaitingForCarrierAuthenticationResult => '正在等待运营商鉴权结果…';

  @override
  String get voWifiConfirmingTheAuthenticatedTunnel => '正在确认已认证的加密隧道…';

  @override
  String get voWifiPreparingTheEncryptedTunnel => '正在初始化 IPSec 加密隧道…';

  @override
  String get voWifiConnectingToTheCarrierEPDG => '正在连接运营商 ePDG 网关…';

  @override
  String get voWifiRegisteringWithIMS => '正在向运营商 IMS 核心网注册…';

  @override
  String get voWifiIMSRegistered => 'IMS 已注册在线';

  @override
  String get voWifiWaitingForIMSRegistration => '正在等待 IMS 注册完成…';

  @override
  String get voWifiConnectionInterruptedRetrying => '连接中断，正在自动重连…';

  @override
  String get voWifiConnectionFailed => 'Wi-Fi 通话连接失败';

  @override
  String get voWifiSessionStoppedWhileTheAppWasInTheBackground =>
      '应用处于后台期间会话已停止';

  @override
  String get voWifiDisconnected => '未连接';

  @override
  String get voWifiReadyToConnectWithTheActiveSIM => '已就绪，可使用当前激活 SIM 卡发起连接';

  @override
  String get voWifiShowSensitiveInformation => '显示完整号码与正文';

  @override
  String get voWifiHideSensitiveInformation => '隐藏敏感号码与正文';

  @override
  String get voWifiTheActionCouldNotBeCompletedTryAgain => '操作未能完成，请重试。';

  @override
  String get voWifiSpeaker => '扬声器';

  @override
  String get voWifiMute => '静音';

  @override
  String get voWifiHideKeypad => '收起拨号盘';

  @override
  String get voWifiEndCall => '结束通话';

  @override
  String get voWifiDeleteRecords => '确认删除记录？';

  @override
  String get voWifiCancel => '取消';

  @override
  String get voWifiDelete => '删除';

  @override
  String get voWifiCouldNotUpdateRecordsTryAgain => '无法更新记录，请重试。';

  @override
  String get voWifiDone => '完成';

  @override
  String get voWifiEdit => '批量管理';

  @override
  String get voWifiDeselectAll => '取消全选';

  @override
  String get voWifiSelectAll => '全选';

  @override
  String get voWifiDeleteSelected => '删除所选';

  @override
  String get voWifiRead => '标记已读';

  @override
  String voWifiDeleteRecordCount(int count) {
    return '确定从本机删除所选的 $count 条记录？此操作不可撤销。';
  }

  @override
  String voWifiSelectedRecordCount(int count) {
    return '已选择 $count 条记录';
  }

  @override
  String get voWifiIMEIMustContain15Digits => 'IMEI 必须为 15 位纯数字';

  @override
  String get voWifiIMEIMustHave15DigitsAndAValidCheck =>
      'IMEI 必须为 15 位数字且通过 Luhn 校验位验证';

  @override
  String get voWifiCouldNotSaveWiFiCallingSettings => '无法保存 Wi-Fi 通话配置';

  @override
  String get voWifiTheNativeWiFiCallingEngineIsUnavailableIn =>
      '当前构建版本未内置原生 Wi-Fi 通话引擎';

  @override
  String get voWifiCallKitRejectedTheTransactionBecauseTheAppNeedsThe =>
      '系统通话服务拒绝了该请求，请确认后台通话权限已开启。';

  @override
  String get voWifiAWiFiCallingSessionIsAlreadyActive => '已有正在运行的 Wi-Fi 通话会话';

  @override
  String get voWifiThisReaderDoesNotSupportWiFiCalling => '当前读卡通道不支持 Wi-Fi 通话';

  @override
  String get voWifiConnectThisReaderInManageBeforeStartingWiFi =>
      '请先在卡片管理页连接此读卡器，再启动 Wi-Fi 通话';

  @override
  String get voWifiTheSIMReaderDisconnected => 'SIM 读卡器连接已断开';

  @override
  String get voWifiTheActiveSIMDidNotProvideAnIMSI => '当前激活 SIM 卡未返回有效的 IMSI';

  @override
  String get voWifiWiFiCallingIsNotReady => 'Wi-Fi 通话尚未就绪';

  @override
  String get voWifiIMSMessagingIsNotRegistered => 'IMS 短信通道尚未完成注册';

  @override
  String get voWifiSIMSessionChanged => 'SIM 卡会话已变更';

  @override
  String get voWifiSIMSessionHasEnded => 'SIM 卡会话已结束';

  @override
  String get voWifiSIMSessionWasCancelled => 'SIM 卡会话已取消。';

  @override
  String get voWifiIncomingSMSCouldNotBeSavedOnThisDevice => '收到的短信无法保存到本机存储';

  @override
  String get voWifiMicrophonePermissionIsRequiredToMakeACall =>
      '发起语音通话前需要授予麦克风权限。';

  @override
  String get voWifiOpenTheAppToConnectVoWiFi => '请打开应用以连接 Wi-Fi 通话。';

  @override
  String get voWifiStopTheCurrentVoWiFiSessionBeforeConnecting =>
      '发起新连接前，请先断开当前 Wi-Fi 通话会话。';

  @override
  String get voWifiConnectionCancelled => '连接已取消。';

  @override
  String get voWifiTheSIMReaderDidNotAnswerWithin30Seconds =>
      'SIM 读卡器在 30 秒内未响应。';

  @override
  String get voWifiNewWiFiSMS => '收到新 Wi-Fi 短信';

  @override
  String get voWifiOpenToReadYourMessage => '点击打开应用查看完整短信。';

  @override
  String get voWifiReaderInUse => 'Wi-Fi 通话正在占用读卡器，请先断开后再管理卡片。';

  @override
  String get voWifiCouldNotConfirmConnectionState => '无法确认当前 Wi-Fi 通话连接状态';

  @override
  String get voWifiCannotCorrectSIMCommandLength => '无法自动修正 SIM APDU 指令长度';

  @override
  String get voWifiIncompleteSIMResponse => 'SIM 卡返回的响应数据不完整';

  @override
  String get voWifiInvalidSIMCommandBatch => '无效的 SIM 批量指令请求';

  @override
  String get voWifiInvalidSIMCommandBatchSize => 'SIM 批量指令数量超出限制';

  @override
  String get voWifiInvalidSIMCommandEncoding => '无效的 SIM 指令编码格式';

  @override
  String get voWifiInvalidWiFiCallingResponse => '无效的 Wi-Fi 通话引擎响应';

  @override
  String get voWifiInvalidIncomingSMSSegments => '入站短信分片格式无效';

  @override
  String get voWifiSIMResponseExceedsSizeLimit => 'SIM 卡响应数据超出长度限制';

  @override
  String get voWifiTheSIMReaderDidNotReconnectPleaseRetry =>
      'SIM 读卡器未能自动重连，请手动重试。';

  @override
  String get voWifiTheSIMReaderDisconnectedReconnectItAndTryWi =>
      'SIM 读卡器已断开，请重新连接读卡器后再试 Wi-Fi 通话。';

  @override
  String get voWifiTheNativeEngineReportedAnError => '原生 Wi-Fi 通话引擎报告异常';

  @override
  String get voWifiTooManySIMResponseContinuations => 'SIM 卡分段响应次数过多';

  @override
  String get voWifiUnknownWiFiCallingCallback => '收到未知的 Wi-Fi 通话回调事件';

  @override
  String voWifiSimStatus(String status) {
    return 'SIM 状态 $status';
  }

  @override
  String get adbBridgeTitle => '通过电脑 ADB 连接';

  @override
  String get adbBridgeSubtitle => '通过一次性 ADB 会话直连卡片 — 免 Root、免 Shizuku';

  @override
  String get adbBridgeDescription =>
      '访问本机 SIM/eUICC 通道需要系统信任的调用身份，普通应用默认无此权限，而电脑可通过 ADB 以 shell 身份启动临时桥接助手。\n\n将手机连接电脑并开启 USB 调试后，点击开始连接，复制下方命令并在倒计时内于电脑终端执行。请保持该终端窗口开启（关闭即结束会话）；重启手机或更新应用后需重新连接。';

  @override
  String get adbBridgeStart => '开始连接';

  @override
  String get adbBridgeRestart => '重新开始连接';

  @override
  String get adbBridgeDisconnect => '断开连接';

  @override
  String get adbBridgeCopy => '复制 ADB 命令';

  @override
  String get adbBridgeCopied => '命令已复制';

  @override
  String get adbBridgeConnected => '已连接';

  @override
  String get adbBridgeWaiting => '正在等待电脑端执行…';

  @override
  String get adbBridgeDisconnected => '未连接';

  @override
  String adbBridgeWindow(int seconds) {
    return '请在 $seconds 秒内于电脑终端执行该命令。';
  }

  @override
  String get seHalReaderTitle => 'SE HAL（底层直通）';

  @override
  String get seHalReaderSubtitle => '通过安全元件 HAL 直连 SIM 卡与内置 eSIM（需 Shizuku 授权）';

  @override
  String get seHalAdvancedSettings => 'SE HAL 高级设置';

  @override
  String seHalBorrowSlot(int slot) {
    return 'SIM$slot：借用通道 1';
  }

  @override
  String get seHalBorrowHint => '关闭时将新建逻辑通道；仅当通道 1 已选中 ISD-R 时才可开启。';

  @override
  String get seHalBorrowTitle => '借用通道 1？';

  @override
  String seHalBorrowWarning(int slot) {
    return '仅当 SIM$slot 的通道 1 当前已处于 ISD-R 选中态时才可开启；向其他应用发送指令可能导致异常。操作完成后请及时关闭。';
  }

  @override
  String get seHalBorrowConfirm => '确认借用';

  @override
  String get seHalDownloadTitle => 'SE HAL：实验性下载写卡';

  @override
  String get seHalInstallWarning =>
      '此操作将写入新配置并保留现有卡片。完成前请勿使用其他 LPA 或拔出 SIM 卡；若失败请先刷新列表核对后再重试激活码。';

  @override
  String get seHalPreviewWarning =>
      '预览仅与服务器及卡片握手核验，不会实际写入；正式安装前会再次确认。期间请勿同时使用其他 LPA。';

  @override
  String get seHalAcceptInstall => '立即安装';

  @override
  String get seHalContinuePreview => '继续预览';

  @override
  String get seHalDownloadUnusedQr => '下载（仅限未使用的二维码）';

  @override
  String get seHalReturnToEnable => '返回卡片列表启用';

  @override
  String get seHalSwitchTitle => 'SE HAL：启用配置';

  @override
  String get seHalDisableTitle => 'SE HAL：停用配置';

  @override
  String get seHalEnableWarning => '当前已启用的配置将被停用，移动网络会短暂重连。若状态未更新，请先重启手机核对后再试。';

  @override
  String get seHalDisableWarning => '停用后该配置的通话与数据将中断。若状态未更新，请先重启手机核对后再试。';

  @override
  String get seHalAcceptSwitch => '启用';

  @override
  String get seHalAcceptDisable => '停用';

  @override
  String get seHalStateChanged => '配置状态已变更；若信号未自动恢复，请重启设备。';

  @override
  String seHalStateUnknown(String error) {
    return 'SE HAL：$error\n当前执行结果未知，请先刷新列表核对卡片状态后再重试。';
  }

  @override
  String get seHalInstallNotVerified =>
      'SE HAL：无法确认写入状态，请先刷新卡片列表核对后再决定是否重试激活码。';

  @override
  String seHalDeleteUnknown(String error) {
    return '无法确认删除状态：$error\n请刷新卡片列表核对。';
  }

  @override
  String get pluginEsimCcRewards => 'eSIM.cc 积分奖励';

  @override
  String get pluginEsimCcPortal => 'eSIM.cc 控制台';

  @override
  String get pluginEsimGgProfile => 'eSIM.gg 账户资料';

  @override
  String get pluginEsimGgPortal => 'eSIM.gg 控制台';

  @override
  String get pluginEsimGgWelcome => '欢迎访问 eSIM.gg 控制台';

  @override
  String get pluginVisitWebsite => '访问官网';

  @override
  String get omapiEuiccDetectedTitle => '保持此 eUICC 卡槽处于开启状态';

  @override
  String get omapiEuiccSystemDisableWarning =>
      '在 Android 系统设置中停用该 SIM/eSIM 卡槽可能导致 OMAPI 无法检测到芯片；请直接在本应用内切换或停用卡片配置。若系统卡槽已关闭，请先在系统设置中重新开启后再刷新读卡器列表。';

  @override
  String get deleteNotificationHistoryEntry => '删除本地通知历史记录';

  @override
  String get strictSmdpTlsTitle => '严格校验 SM-DP+ TLS 证书';

  @override
  String get strictSmdpTlsSubtitle =>
      '信任系统 CA 与内置 GSMA 正式根证书以防激活码嗅探；遇到证书链不规范的冷门卡时请关闭';

  @override
  String get strictSmdpTlsBadge => '严格 TLS';

  @override
  String get strictSmdpTlsHandshakeHint =>
      '当前已开启「严格校验 SM-DP+ TLS 证书」，该卡商服务器的 TLS 证书链未通过系统 CA 或 GSMA 正式根证书核验。若确认卡商与当前网络环境可信，可关闭严格校验后重试。';

  @override
  String get strictSmdpTlsDisableAndRetry => '关闭严格 TLS 校验并返回重试';

  @override
  String get gatewayAllowLanHttpTitle => '允许局域网明文直连 (LAN HTTP)';

  @override
  String get gatewayAllowLanHttpOnSubtitle =>
      '已开放局域网私有 IP 监听；离开家庭可信 Wi-Fi 时建议关闭';

  @override
  String get gatewayAllowLanHttpOffSubtitle =>
      '默认仅监听本机回环与 Tailscale 加密网，防止公共 Wi-Fi 嗅探';

  @override
  String gatewayLanBindUpdatedToast(String address) {
    return '网关监听范围已切换：$address';
  }

  @override
  String get profileActiveBadge => '驻网中';

  @override
  String get profileTempActiveBadge => '临时驻网';

  @override
  String get advancedSettings => '高级设置';

  @override
  String get advancedSettingsSubtitle => '数据库备份、ISD-R AID、IMEI/TAC 与开发者诊断';

  @override
  String get displaySettingsSubtitle => '明暗外观、卡片密度与数值显示偏好';

  @override
  String get displayHeroDescription => '支持跟随系统、浅色与深色外观，室内暗光与户外阳光下均清晰易读。';

  @override
  String get clear => '清除';

  @override
  String get copy => '复制';

  @override
  String get reset => '重置';

  @override
  String get themeFollowSystem => '跟随系统';

  @override
  String get themeCeramicLight => '陶瓷白钛';

  @override
  String get themeObsidianDark => '黑曜暗钛';

  @override
  String get navTabCards => '卡片矩阵';

  @override
  String get navTabLinkage => '3D 联动';

  @override
  String get navTabLinkageHint => '基带监控、代理联动与虚拟定位';

  @override
  String get navTabComms => '通信接码';

  @override
  String get navTabCommsHint => 'Wi-Fi 通话、短信验证码与远控网关';

  @override
  String get navTabVault => '金库诊断';

  @override
  String get navTabVaultHint => '保号账本、LPA 囤卡库与离线排障';

  @override
  String get linkageHubTitle => '3D 环境联动中枢';

  @override
  String get linkageTabBaseband => '基带态势';

  @override
  String get linkageTabProxy => '代理联动';

  @override
  String get linkageTabLocation => '虚拟定位';

  @override
  String get commsHubTitle => '通信与接码中枢';

  @override
  String get commsTabVoWifi => 'Wi-Fi 通话';

  @override
  String get commsTabSmsGateway => '短信接码与远控';

  @override
  String get vaultHubTitle => '金库与系统诊断';

  @override
  String get vaultHubSubtitle => '保号账本 · 囤卡保险箱 · 离线排障 · 系统诊断';

  @override
  String get vaultStatPendingCards => '待激活囤卡';

  @override
  String get vaultStatDueSoon => '近期需保号';

  @override
  String get vaultStatBoundServices => '已绑重要服务';

  @override
  String get vaultChipFreeNvram => '当前芯片可用 NVRAM';

  @override
  String get vaultReaderQuickActions => '当前读卡器快捷操作';

  @override
  String get vaultQuickPlainSim => '实体 SIM 诊断 & 芯片短信';

  @override
  String get vaultQuickSimPin => 'SIM PIN / PUK 管理';

  @override
  String get vaultCardLedgerTitle => '保号账本与资费日历';

  @override
  String get vaultCardLedgerSubtitle => '记录海外卡余额、单次保号成本与到期日历';

  @override
  String get vaultBadgeBidirectionalSync => '双向同步';

  @override
  String vaultBadgeDueCount(int count) {
    return '近期到期 $count 张';
  }

  @override
  String get vaultCardDormantTitle => '未启用 LPA 卡片保险箱';

  @override
  String get vaultCardDormantSubtitle => '加密托管待写激活码，对比芯片容量一键写卡';

  @override
  String vaultBadgePendingCount(int count) {
    return '待激活 $count 张';
  }

  @override
  String get vaultCardBindingTitle => '服务绑定与防误删台账';

  @override
  String get vaultCardBindingSubtitle => '登记重要账号绑卡关系，删卡前自动拦截警示';

  @override
  String vaultBadgeBoundCount(int count) {
    return '已登记 $count 项';
  }

  @override
  String get vaultCardOfflineTitle => '离线运营商与容量工具箱';

  @override
  String get vaultCardOfflineSubtitle => '离线查询主流运营商 PLMN、APN 与 ePDG 配置';

  @override
  String get vaultCardVoWifiTitle => '独立 Wi-Fi 通话控制台';

  @override
  String get vaultCardVoWifiSubtitle => '通过读卡器拉起 VoWiFi 短信、语音与 USSD';

  @override
  String get vaultCardDisplayTitle => '外观模式与排版设置';

  @override
  String get vaultCardDisplaySubtitle => '切换浅色/深色外观、卡片密度与显示偏好';

  @override
  String get vaultCardDiagTitle => '硬件诊断与缓存维护';

  @override
  String get vaultCardDiagSubtitle => '查看读卡器排查报告与清理本地运行日志';

  @override
  String get stashToPendingVault => '暂存到未启用卡片保险箱';

  @override
  String get sortKeepAlive => '保号优先';

  @override
  String get tempOtpSwitch5Min => '5 分钟临时切卡接码';

  @override
  String get roamingDataGuardActivePill => '流量卫士';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');

  @override
  String get addBluetoothReader => '新增藍牙讀卡器';

  @override
  String get bluetoothSetupFailed => '無法設定藍牙讀卡器。請確認藍牙已開啟且讀卡器在附近後重試。';

  @override
  String get networkStatusTab => '網路狀態';

  @override
  String get networkStatusTitle => '網路註冊狀態';

  @override
  String get networkStatusSubtitle => '僅在本機讀取 Android 訂閱與無線電狀態';

  @override
  String get networkStatusPrivacy =>
      '此頁面僅在本機讀取 Android 訂閱與無線電狀態；不會讀取簡訊、修改 eSIM 設定，也不會上傳這些狀態。';

  @override
  String get networkStatusPermissionRequired => '需要電話狀態權限';

  @override
  String get networkStatusPermissionMessage =>
      '授予電話狀態權限後，應用程式才能讀取 Android 活動訂閱、網路註冊及訊號狀態。本頁不讀取簡訊或設定檔內容。';

  @override
  String get networkStatusGrantPermission => '授予電話狀態權限';

  @override
  String get networkStatusNoSubscriptions =>
      'Android 未回報活動訂閱。僅透過 OMAPI 暴露的可插拔 eUICC 可能不會顯示於此處。';

  @override
  String get networkStatusUnavailable => 'Android 無法在此裝置上提供訂閱狀態。';

  @override
  String get networkStatusUnsupported => '即時狀態需要 Android 12 或更高版本及可用的電話訂閱服務。';

  @override
  String get networkStatusSubscription => '訂閱';

  @override
  String get networkStatusCarrier => '電信商';

  @override
  String networkStatusSlot(int slot) {
    return 'SIM 卡槽 $slot';
  }

  @override
  String get networkStatusVoiceRegistration => '語音註冊狀態';

  @override
  String get networkStatusInService => '已註冊';

  @override
  String get networkStatusOutOfService => '未註冊';

  @override
  String get networkStatusEmergencyOnly => '僅限緊急呼叫';

  @override
  String get networkStatusRadioOff => '無線電已關閉';

  @override
  String get networkStatusRoaming => '漫遊';

  @override
  String get networkStatusSignal => '訊號';

  @override
  String get networkStatusYes => '是';

  @override
  String get networkStatusNo => '否';

  @override
  String get networkStatusWaiting => '正在等待 Android 電話狀態…';

  @override
  String get networkStatusLimits =>
      'dBm 是 Android 回報的有效基地台訊號讀數；語音已註冊不代表簡訊一定能送達。';

  @override
  String get wfcTitle => 'Wi-Fi 通話';

  @override
  String get wfcSubtitle => '依訂閱控制手機自身的 IMS 開關';

  @override
  String get wfcRootRequired =>
      'Wi-Fi 通話需要 Root：平台 Setter 為簽章級權限，因此此處直接寫入訂閱資料表。';

  @override
  String get wfcModeWifiOnly => '僅 Wi-Fi';

  @override
  String get wfcModeCellularPreferred => '行動網路優先';

  @override
  String get wfcModeWifiPreferred => 'Wi-Fi 優先';

  @override
  String get wfcModeUnknown => '未知';

  @override
  String get wfcEnabled => '已開啟';

  @override
  String get wfcRoamingEnabled => '漫遊';

  @override
  String get wfcReloadHint => '執行中的 IMS 堆疊會沿用舊值，直到重新讀取。重新載入會重啟一次射頻。';

  @override
  String get wfcReload => '重新載入 IMS';

  @override
  String get wfcReloaded => 'IMS 已重新載入';

  @override
  String get wfcWriteFailed => '訂閱資料表拒絕了此次修改。';

  @override
  String get wfcNoSubscription => '目前讀卡器沒有可用的訂閱。';

  @override
  String get smsRelayTab => '簡訊轉發';

  @override
  String get locationConsoleTab => '虛擬定位';

  @override
  String get proxyConsoleTab => '網路代理';

  @override
  String get smsRelayTitle => '簡訊轉發';

  @override
  String get smsRelaySubtitle => '將收到的簡訊轉發至您設定的 HTTPS Webhook 或 Telegram 目的地。';

  @override
  String get smsRelayPrivacy =>
      '啟用後，寄件者、完整簡訊內文（可能含驗證碼）及可用的卡槽、訂閱 ID、電信商資訊會傳送至所選 HTTPS Webhook 或 Telegram 會話。群組和頻道成員可能看到這些訊息。本應用程式不儲存簡訊內文，也不寫入日誌；請僅設定您本人控制的目的地。';

  @override
  String get smsRelayUnavailable =>
      '簡訊轉發僅包含於 eSIM-RoamPilot Android APK 中；此建置版本無法接收簡訊。';

  @override
  String get smsRelayPermissionRequired => '需要接收簡訊權限';

  @override
  String get smsRelayPermissionHelp =>
      '需要 RECEIVE_SMS 才能接收 Android 投遞的入站簡訊。本應用程式不請求讀取簡訊歷史或傳送簡訊的權限。';

  @override
  String get smsRelayGrantPermission => '授予簡訊權限';

  @override
  String get smsRelayForwardingEnabled => '轉發收到的簡訊';

  @override
  String get smsRelayDestination => '投遞目標';

  @override
  String get smsRelayWebhook => 'HTTPS Webhook';

  @override
  String get smsRelayTelegram => 'Telegram Bot';

  @override
  String get smsRelayTelegramSetupHelp =>
      '透過 @BotFather 建立專用 Bot。私訊可傳送 /start 後點按「尋找私訊」。群組或頻道請加入有發訊權限的 Bot，手動填寫負數 Chat ID，核對並測試後再開啟。遠端控制共用此 Chat ID：選擇群組/頻道後私訊遠控暫停，改回私訊目的地恢復；群內控制仍被禁止。尋找功能使用 getUpdates，不能同時設定 Bot Webhook。';

  @override
  String get smsRelayBotToken => 'Telegram Bot Token';

  @override
  String get smsRelayTelegramTokenStored =>
      'Telegram Bot Token 已使用 Android Keystore 加密儲存。';

  @override
  String get smsRelayPrivateChat => 'Telegram 目的地 Chat ID（群組/頻道為負數）';

  @override
  String get smsRelayFindPrivateChat => '尋找私訊';

  @override
  String get smsRelayConfirmPrivateChat => '確認 Telegram 目的地';

  @override
  String smsRelayDiscoveredPrivateChat(String displayName, String chatId) {
    return '發現帳號 $displayName（Chat ID $chatId）。請確認這是您自己的帳號；簡訊內文會轉發至此處。';
  }

  @override
  String get smsRelayUsePrivateChat => '使用此私訊';

  @override
  String get smsRelayPrivateChatNotFound =>
      '找不到待處理的私訊 /start 訊息。請開啟 Bot 傳送 /start 後重試。';

  @override
  String get smsRelayInvalidPrivateChat =>
      '請填寫非零數字 Chat ID，或先尋找私訊；群組和頻道使用負數 ID。';

  @override
  String get smsRelayBotTokenRequired => '儲存前請輸入 Telegram Bot Token。';

  @override
  String get smsRelayTelegramRequestFailed =>
      'Telegram 請求失敗。請檢查 Token、網路、目的地 Chat ID 及 Bot 發訊權限。';

  @override
  String get smsRelayTestTelegram => '傳送測試訊息';

  @override
  String get smsRelayTelegramTestSent => 'Telegram 測試訊息已傳送。';

  @override
  String get smsRelayEndpoint => 'HTTPS Webhook 位址';

  @override
  String get smsRelayEndpointHint => 'https://your-server.example/api/sms';

  @override
  String get smsRelayToken => 'Bearer Token';

  @override
  String get smsRelayTokenHint => '留空代表保留已儲存的 Token';

  @override
  String get smsRelayTokenStored => 'Bearer Token 使用 Android Keystore 加密儲存。';

  @override
  String get smsRelayInvalidEndpoint =>
      '請輸入含主機名稱的絕對 HTTPS URL；URL 中不得包含帳號、密碼或片段。';

  @override
  String get smsRelayTokenRequired => '儲存前請輸入 Bearer Token。';

  @override
  String get smsRelaySettingsFailed => '無法讀取或儲存簡訊轉發設定。';

  @override
  String get smsRelaySaved => '簡訊轉發設定已儲存。';

  @override
  String get smsRelayClearToken => '刪除已儲存的憑證？';

  @override
  String get smsRelayClearTokenConfirm =>
      '這會刪除 Webhook 與 Telegram Bot Token，並關閉簡訊轉發。';

  @override
  String get smsRelayForgetToken => '刪除憑證';

  @override
  String get smsRelaySave => '儲存';

  @override
  String get smsRelayPermissionDenied => '簡訊權限已拒絕。請在應用程式設定中授予權限後再啟用轉發。';

  @override
  String get smsRelayNoDelivery => '尚未轉發過簡訊。';

  @override
  String smsRelayDeliveryFailed(String error) {
    return '上次投遞失敗（$error）。不會自動重試。';
  }

  @override
  String smsRelayLastDelivery(String time) {
    return '最近一次成功投遞：$time';
  }

  @override
  String get settingsTitle => '設定';

  @override
  String get displaySettings => '顯示設定';

  @override
  String get appearance => '外觀';

  @override
  String get appearanceSubtitle => '自定義主題、布局和顯示偏好';

  @override
  String get darkMode => '深色模式';

  @override
  String get themeStyle => '主題樣式';

  @override
  String get themeStyleSubtitle => '在自定義和 MD3 樣式之間選擇';

  @override
  String get customDesign => 'Nekoko 樣式';

  @override
  String get stockMD3 => '原生 MD3';

  @override
  String get waterfallLayout => '瀑布流布局';

  @override
  String get waterfallLayoutSubtitle => '在寬屏上使用磚塊式布局';

  @override
  String get system => '跟隨系統';

  @override
  String get light => '淺色';

  @override
  String get dark => '深色';

  @override
  String get language => '語言';

  @override
  String get systemLanguage => '系統語言';

  @override
  String get general => '一般';

  @override
  String get ui => '使用者介面';

  @override
  String get autoLoadProfiles => '自動載入設定檔';

  @override
  String get autoLoadProfilesSubtitle => '選擇讀卡機時自動載入卡片設定';

  @override
  String get loadProfileIcons => '載入設定檔圖示';

  @override
  String get loadProfileIconsSubtitle => '從eUICC讀取圖示（較慢）';

  @override
  String get useNekokoIcons => '使用 Nekoko Cloud 圖示';

  @override
  String get useNekokoIconsSubtitle => '從 Nekoko 獲取電信商圖示';

  @override
  String get forceDeviceDropdown => '強制從下拉選單選擇裝置';

  @override
  String get forceDeviceDropdownSubtitle => '始終使用下拉選單選擇裝置';

  @override
  String get sizeDisplayUnit => '容量顯示單位';

  @override
  String get sizeDisplayUnitSubtitle => '儲存容量的顯示格式';

  @override
  String get phoneFormat => '電話號碼格式';

  @override
  String get phoneFormatSubtitle => '顯示電話號碼的格式';

  @override
  String get notifications => '通知';

  @override
  String get notificationSettings => '通知設定';

  @override
  String get notificationSettingsSubtitle => '設定自動處理和清理';

  @override
  String get notificationHistory => '通知記錄';

  @override
  String get notificationHistorySubtitle => '搜尋、管理和重發已發送的通知';

  @override
  String get tagsAndReminders => '標籤與提醒';

  @override
  String get tagManager => '標籤管理';

  @override
  String get tagManagerSubtitle => '建立和編輯設定檔標籤';

  @override
  String get tagReminders => '標籤提醒';

  @override
  String get tagRemindersSubtitle => '基於日期標籤的排程通知';

  @override
  String get manageTagsAndReminders => '管理標籤與提醒';

  @override
  String get manageTagsAndRemindersSubtitle => '設定標籤、權限和測試警報';

  @override
  String get viewScheduledReminders => '檢視已排程的提醒';

  @override
  String get viewScheduledRemindersSubtitle => '管理即將到來的標籤通知';

  @override
  String get connectivity => '連線';

  @override
  String get remoteReaders => '遠端讀卡機';

  @override
  String get remoteReadersSubtitle => '配置 RemoCard 配件應用';

  @override
  String get enableBle => '藍牙連接器';

  @override
  String get enableBleSubtitle => '啟用掃描和連接藍牙讀卡器';

  @override
  String get enableCcid => 'USB CCID 連接器';

  @override
  String get enableCcidSubtitle => '啟用 USB 智能卡讀卡器 (CCID)';

  @override
  String get enableOmapi => 'OMAPI 連接器';

  @override
  String get enableOmapiSubtitle => '通過 OMAPI 啟用內建 eUICC 存取';

  @override
  String get enableTmapi => 'Telephony API 連接器';

  @override
  String get enableTmapiSubtitle => '通過 Telephony API API 啟用特權存取';

  @override
  String get readerTypes => '讀卡機類型';

  @override
  String get readerTypesSubtitle => '管理已啟用的讀卡機類型（CCID、藍牙、遠端等）';

  @override
  String get enabledReaderTypes => '已啟用的讀卡機類型';

  @override
  String get enabledReaderTypesSubtitle => '控制應用程式中可用的讀卡機類型';

  @override
  String get remoteReaderSettings => '遠端讀卡機設定';

  @override
  String get remoteReaderSettingsSubtitle => '設定遠端讀卡機伺服器和連線';

  @override
  String get ccidReaderTitle => 'CCID（USB/PC/SC）';

  @override
  String get ccidReaderSubtitle => 'USB智慧卡讀卡機和PC/SC裝置';

  @override
  String get bluetoothReaderTitle => '藍牙';

  @override
  String get bluetoothReaderSubtitle => '藍牙LE智慧卡讀卡機和寫卡機';

  @override
  String get remoteReadersTitle => '遠端讀卡機';

  @override
  String get remoteReadersConnectorSubtitle => '網路連接的遠端智慧卡讀卡機';

  @override
  String get omapiReaderTitle => 'OMAPI';

  @override
  String get omapiReaderSubtitle => '透過Open Mobile API的內建SIM卡槽';

  @override
  String get tmapiReaderTitle => '系統電話通道 (TMAPI)';

  @override
  String get tmapiReaderSubtitle => '透過Telephony API的內建eSIM';

  @override
  String get remoteServerConfiguration => '遠端伺服器設定';

  @override
  String get remoteServerConfigurationSubtitle => '管理遠端讀卡機伺服器和連線設定';

  @override
  String get enableBrowser => '啟用瀏覽器';

  @override
  String get enableBrowserSubtitle => '在主畫面顯示商店、購買或幫助等額外標籤';

  @override
  String get transport => '傳輸';

  @override
  String get disableRefreshFlags => '禁用重新整理標誌';

  @override
  String get disableRefreshFlagsSubtitle => '不適用於外部讀卡機';

  @override
  String get apduMaxSegmentSize => 'APDU 最大分段大小';

  @override
  String get apduMaxSegmentSizeSubtitle => '每個 APDU 資料塊的最大大小';

  @override
  String get ensureSingleChannel => '確保單通道';

  @override
  String get ensureSingleChannelSubtitle => '在開啟新邏輯通道前關閉其他通道';

  @override
  String get analytics => '分析與雲端服務';

  @override
  String get nekokoCloud => 'Nekoko 雲';

  @override
  String get nekokoCloudSubtitle => '分析安裝數據以改進預測';

  @override
  String get developer => '開發者';

  @override
  String get developerMode => '開發者模式';

  @override
  String get developerModeSubtitle => '啟用進階偵錯功能';

  @override
  String get exportDatabase => '匯出資料庫';

  @override
  String get exportDatabaseSubtitle => '儲存本機資料庫副本';

  @override
  String get openDatabaseFolder => '開啟資料庫資料夾';

  @override
  String get openDatabaseFolderSubtitle => '開啟包含資料庫檔案的資料夾';

  @override
  String get decodeAsn1 => '解碼 ASN.1 記錄 (慢)';

  @override
  String get decodeAsn1Subtitle => '嚴重影響效能';

  @override
  String get viewAppLogs => '檢視應用程式記錄';

  @override
  String get viewAppLogsSubtitle => '檢視收集的應用程式記錄';

  @override
  String get about => '關於';

  @override
  String get version => '版本';

  @override
  String get build => '組建';

  @override
  String get checkUpdates => '檢查更新';

  @override
  String get checkUpdatesSubtitle => '啟動時自動檢查新版本';

  @override
  String get licenses => '開源許可';

  @override
  String get licensesSubtitle => '所使用的開源函式庫的許可資訊';

  @override
  String get noUpdatesFound => '找不到更新';

  @override
  String get profilesTitle => '設定檔列表';

  @override
  String get switchEstkSlot => '切換 eSTK 插槽';

  @override
  String get notificationsButton => '通知';

  @override
  String get downloadProfile => '下載設定檔';

  @override
  String get reconnect => '重新連線';

  @override
  String get bluetoothNotConnected => '藍牙未連接';

  @override
  String get bluetoothNotConnectedSubtitle => '請確保藍牙已開啟且設備在附近。點擊連接以開始使用此設備。';

  @override
  String get bluetoothConnectionFailed => '藍牙連接失敗';

  @override
  String bluetoothConnectionFailedSubtitle(Object error) {
    return '無法連接到藍牙設備。\n\n$error';
  }

  @override
  String get removeDevice => '移除設備';

  @override
  String get retryConnection => '連接';

  @override
  String get remoteConnectionFailed => '遠端讀卡機連線失敗';

  @override
  String remoteConnectionFailedMessage(Object error) {
    return '確保遠端伺服器正在執行且可存取。\n\n$error';
  }

  @override
  String get errorBluetoothTimeout => '藍牙操作超時。請再試一次。';

  @override
  String get errorOmapiSecurity => '安全錯誤：作業系統或 ARA-M 規則拒絕存取該卡片。';

  @override
  String get errorApplicationNotFound =>
      '找不到 eUICC 管理應用程式 (ISD-R)。此卡可能不是 eUICC；若剛當機、切卡中途退出或被其他程式佔用，請切換一次飛航模式或重新開機後再試。';

  @override
  String get changeSettings => '更改設定';

  @override
  String get connectCompatibleReader => '請連接相容的讀卡機以開始。';

  @override
  String get connectReaderMessageBle => '如果您有支援藍牙的 eUICC，也可以掃描藍牙裝置。';

  @override
  String get connectReaderMessageNoBle => '請確保您的 CCID 讀卡機已連接到電腦。';

  @override
  String get downloadSmartCardExtension => '下載智慧卡擴充功能';

  @override
  String get smartCardExtensionMessage => '此瀏覽器需要擴充功能才能存取 USB CCID 讀卡機。';

  @override
  String get scanForBluetooth => '掃描藍牙裝置';

  @override
  String get connectRemote => '連接遠端裝置';

  @override
  String get noCardDetected => '未偵測到卡片';

  @override
  String get noCardDetectedMessage => '在此插槽中未找到可用或活動的 eUICC。';

  @override
  String get noDataLoaded => '未連接';

  @override
  String get loadProfiles => '連接';

  @override
  String get disconnect => '斷開連接';

  @override
  String get disconnecting => '正在中斷連接...';

  @override
  String get profilesEmpty => '卡內無設定檔';

  @override
  String get profilesEmptyMessage => '此 eUICC 卡是空的。';

  @override
  String get renameProfile => '重命名設定檔';

  @override
  String get nickname => '暱稱';

  @override
  String get enterProfileNickname => '輸入設定檔暱稱';

  @override
  String get profileNicknameNote => '注意：標籤透過「標籤管理」選單單獨管理。';

  @override
  String get useProfileIcon => '使用設定檔圖示';

  @override
  String get useProfileIconSubtitle => 'eSIM 卡自帶圖示';

  @override
  String get removeCustomIcon => '移除自訂圖示';

  @override
  String get noRemoteIcon => '該電信商無遠端圖示';

  @override
  String get cancel => '取消';

  @override
  String get ok => '確定';

  @override
  String get save => '儲存';

  @override
  String get delete => '刪除';

  @override
  String get refresh => '重新整理';

  @override
  String get initializing => '正在初始化...';

  @override
  String get refreshingProfiles => '正在重新整理設定檔...';

  @override
  String get retrievingEid => '正在獲取 EID 和資訊...';

  @override
  String get updatingProfile => '正在更新設定檔...';

  @override
  String get manageIsdR => '管理 ISD-R AID';

  @override
  String get manageIsdRSubtitle => '設定 eUICC 的預設應用程式 ID';

  @override
  String get transportFailed => '傳輸失敗';

  @override
  String get remoteTransportFailedMessage =>
      '已連接到遠端伺服器，但命令執行失敗。這通常意味著遠端設備暫時忙碌或與卡片中斷連接。是否重試？';

  @override
  String get retry => '重試';

  @override
  String get scanningForReaders => '正在掃描讀卡機...';

  @override
  String get switchedEstkSlot => '已切換 eSTK 插槽';

  @override
  String get scanningForUnresponsiveDevices => '正在掃描無回應設備...';

  @override
  String get resettingConnection => '正在重設連接...';

  @override
  String get connectingToReader => '正在連接到讀卡機...';

  @override
  String get waitingForBluetooth => '正在等待藍牙開啟…';

  @override
  String get connectingOverBluetooth => '正在透過藍牙連線…';

  @override
  String connectingOverBluetoothAttempt(int attempt, int total) {
    return '正在透過藍牙連線（第 $attempt/$total 次嘗試）…';
  }

  @override
  String get discoveringReaderServices => '正在探索讀卡器服務…';

  @override
  String get settingUpBluetoothLink => '正在建立藍牙通訊鏈路…';

  @override
  String get authenticatingWithReader => '正在與讀卡器進行身分驗證…';

  @override
  String get initializingReader => '正在初始化讀卡器…';

  @override
  String get switchingReaderToEuiccMode => '正在將讀卡器切換至 eUICC 模式…';

  @override
  String get waitingForReaderRestart => '正在等待讀卡器重新啟動…';

  @override
  String get moreOptions => '更多選項';

  @override
  String get retrievingProfiles => '正在獲取設定檔列表...';

  @override
  String get savingProfileMetadata => '正在儲存設定檔元資料...';

  @override
  String get enablingProfile => '正在啟用設定檔...';

  @override
  String get disablingProfile => '正在停用設定檔...';

  @override
  String get deleteProfile => '刪除設定檔';

  @override
  String deleteProfileConfirmation(Object profileName) {
    return '確定要刪除設定檔 $profileName 嗎？\n此操作無法復原。';
  }

  @override
  String get deletingProfile => '正在刪除設定檔...';

  @override
  String get deleting => '正在刪除...';

  @override
  String get dataUsage => '流量消耗';

  @override
  String get details => '詳情';

  @override
  String get rename => '重新命名';

  @override
  String get changeIcon => '變更圖示';

  @override
  String get manageTags => '管理標籤';

  @override
  String get copyIccid => '複製 ICCID';

  @override
  String get notificationProcessingError => '通知正在處理中，無法執行操作';

  @override
  String get operationInProgressError => '操作進行中，請稍候';

  @override
  String iccidCopied(Object iccid) {
    return 'ICCID 已複製: $iccid';
  }

  @override
  String get operationRestricted => '操作受限';

  @override
  String get notificationProcessingDownloadError => '通知仍在處理中。請在下載新設定檔前等待處理完成。';

  @override
  String get operational => '營運級';

  @override
  String get test => '測試級';

  @override
  String get provisioning => '預置級';

  @override
  String get profileDetails => '設定檔詳情';

  @override
  String get profileDetailsSubtitle => '來自 eUICC 該設定檔插槽的資訊。';

  @override
  String get enabled => '已啟用';

  @override
  String get disabled => '已停用';

  @override
  String get tagsManagedSeparately => '注意：標籤透過「管理標籤」選單獨立管理。';

  @override
  String get changeProfileIcon => '變更設定檔圖示';

  @override
  String get selectFromGallery => '從相簿選擇';

  @override
  String get nekokoOperatorIcon => 'Nekoko 營運商圖示';

  @override
  String get iconFromEsim => '來自 eSIM 卡的圖示';

  @override
  String updateIconFailed(Object error) {
    return '更新圖示失敗: $error';
  }

  @override
  String get failedToReadImage => '無法讀取圖片檔案';

  @override
  String get failedToProcessImage => '無法處理圖片';

  @override
  String get customIconSet => '自定義圖示設定成功';

  @override
  String get noMccMnc => '此設定檔沒有可用的 MCC/MNC';

  @override
  String get fetchingRemoteIcon => '正在獲取遠端圖示...';

  @override
  String get remoteIconSaved => '遠端圖示已儲存為自定義圖示';

  @override
  String fetchRemoteIconFailed(Object error) {
    return '獲取遠端圖示失敗: $error';
  }

  @override
  String get noProfileIcon => '沒有可用的設定檔圖示';

  @override
  String get profileIconSaved => '設定檔圖示已儲存為自定義圖示';

  @override
  String get customIconRemoved => '自定義圖示已移除';

  @override
  String get failed => '失敗';

  @override
  String euiccError(Object action) {
    return 'eUICC 在嘗試 $action 設定檔時傳回錯誤。';
  }

  @override
  String get dismiss => '忽略';

  @override
  String get dataPlan => '流量方案';

  @override
  String get used => '已用';

  @override
  String get total => '總量';

  @override
  String expires(Object date) {
    return '到期時間: $date';
  }

  @override
  String get close => '關閉';

  @override
  String get server => '伺服器';

  @override
  String get switchFailed => '切換失敗';

  @override
  String get deviceRefreshFailed => '設備刷新失敗';

  @override
  String get euiccOptions => 'eUICC 選項';

  @override
  String get euiccInfo => 'eUICC 資訊';

  @override
  String get hideEid => '隱藏 EID';

  @override
  String get showEid => '顯示 EID';

  @override
  String get copyEid => '複製 EID';

  @override
  String get eidCopied => 'EID 已複製到剪貼簿';

  @override
  String get connectRemotes => '連接遠端';

  @override
  String get configureRemotes => '設定遠端';

  @override
  String get connectingToRemoteReaders => '正在背景連接遠端讀卡機...';

  @override
  String get noRemoteReadersFound => '未找到遠端讀卡機';

  @override
  String connectedRemoteReaders(Object count) {
    return '已連接 $count 個遠端讀卡機';
  }

  @override
  String failedToConnectRemoteReaders(Object error) {
    return '連接遠端讀卡機失敗: $error';
  }

  @override
  String get remoteReaderPassword => '遠端讀卡機密碼';

  @override
  String get remoteReaderPasswordSubtitle => '此遠端讀卡機需要密碼。';

  @override
  String get password => '密碼';

  @override
  String get deleteConnection => '移除連線';

  @override
  String get connect => '連接';

  @override
  String get remoteReaderConnectionFailed => '遠端讀卡機連接失敗';

  @override
  String remoteReaderConnectionFailedSubtitle(Object error) {
    return '請確保遠端伺服器正在執行且可存取。\n\n$error';
  }

  @override
  String get connectReader => '連接相容的讀卡機以開始。';

  @override
  String get connectReaderSubtitleBle => '如果您有支援藍牙的 eUICC，也可以掃描相容的藍牙設備。';

  @override
  String get connectReaderSubtitleCcid => '請確保您的 CCID 讀卡機已連接到電腦。';

  @override
  String get downloadExtension => '下載智慧卡擴充功能';

  @override
  String get downloadExtensionSubtitle => '在此瀏覽器中存取 USB CCID 讀卡機需要該擴充功能。';

  @override
  String get cardUnsupported => '不支援該卡片';

  @override
  String get cardUnsupportedSubtitle =>
      '此卡片可能不是 eUICC，或者該讀卡機不支援此卡片，或者正在被其他程式佔用。';

  @override
  String get omapiWelcome => '好消息 — 您的設備支援 OMAPI，極有可能相容可拆卸 eUICC 卡片！';

  @override
  String get supportedDevices => '支援的設備';

  @override
  String get aboutAram => '關於 ARA-M';

  @override
  String get accessDenied => '存取被拒絕';

  @override
  String get accessDeniedSubtitle =>
      '存取此 eUICC 需要營運商權限。該卡片的 ARA-M 允許列表與此應用程式的簽章不符。';

  @override
  String get noCardDetectedSubtitle => '在此插槽中未找到不支援或活動的 eUICC。';

  @override
  String get noProfilesInstalled => '未安裝任何設定檔';

  @override
  String get noProfilesInstalledSubtitle => '此 eUICC 卡片是空的。';

  @override
  String get cardRefreshingTitle => '正在重新整理卡片';

  @override
  String get cardRefreshingMessage => '卡片正在更新狀態。此時無法檢索個人資料列表。請等待幾秒鐘，然後重試。';

  @override
  String get useRemoteIcon => '使用遠端圖示';

  @override
  String get bleDisconnectedTitle => '藍牙連線中斷';

  @override
  String get bleDisconnectedMessage => '與讀卡機的連線突然中斷。請確認它在附近並已開啟。';

  @override
  String get cardStuckRefreshingMessage => '設定檔狀態正在更改——如果卡住，請手動將SIM卡重新插入。';

  @override
  String get cardNeedsReplugTitle => '請重新插拔 SIM 卡';

  @override
  String get cardNeedsReplugMessage =>
      '卡片未交出其 eUICC 小程式，因此目前無法管理。請取出 SIM 卡後重新插入，然後再試一次。';

  @override
  String get activationCodeTitle => '激活碼';

  @override
  String get activationCodeSubtitle => '掃描二維碼、拖拽圖片或手動輸入 LPA 字串。';

  @override
  String get fullActivationCodeLabel => '完整激活碼';

  @override
  String get fullActivationCodeHint => 'LPA:1\$smdp.io\$MATCHING-ID';

  @override
  String get pasteFromClipboardTooltip => '從剪貼板粘貼';

  @override
  String get selectFromGalleryTooltip => '從相冊選擇';

  @override
  String get scanQrCodeTooltip => '掃描二維碼';

  @override
  String get smdpAddressLabel => 'SM-DP+ 地址';

  @override
  String get smdpAddressHint => 'smdp.io';

  @override
  String get matchingIdLabel => '匹配 ID';

  @override
  String get matchingIdHint => 'ABC-123';

  @override
  String get smdpOidLabel => 'SM-DP+ OID';

  @override
  String get confirmationCodeLabel => '確認碼';

  @override
  String get confirmationCodeHint => '輸入確認碼';

  @override
  String get continueButton => '繼續';

  @override
  String get invalidLpaClipboard => '剪貼板不包含有效的 LPA 字串。';

  @override
  String get invalidFqdnFormat => 'FQDN 格式無效';

  @override
  String get invalidMatchingIdChars => '匹配 ID 包含非法字符';

  @override
  String get invalidOidFormat => 'OID 格式無效 (例如 1.2.840...)';

  @override
  String get activationCodeRequired => '必須輸入激活碼';

  @override
  String get invalidLpaFormatGeneric => 'LPA 格式無效';

  @override
  String get smdpAddressRequired => '必須輸入 SM-DP+ 地址';

  @override
  String get loadingNotifications => '正在加載通知...';

  @override
  String get vowifi => 'VoWiFi';

  @override
  String get vowifiSubtitle => '實驗性功能；需要相容的外接讀卡機';

  @override
  String get vowifiDisclaimerTitle => '啟用實驗性 VoWiFi？';

  @override
  String get vowifiDisclaimerBody =>
      'VoWiFi 為實驗性功能。它會直接與您的行動網路電信商通訊，且僅支援相容原始 APDU 的外接 SIM/eSIM 讀卡機。電信商與讀卡機的相容性可能有所不同。';

  @override
  String get processing => '處理中...';

  @override
  String get analyzingImage => '正在分析圖片...';

  @override
  String get noQrFoundInImage => '圖片中未找到二維碼';

  @override
  String get invalidAcInImage => '圖片中包含無效的激活碼';

  @override
  String get invalidAcFormatDetailed => '啟動碼格式無效。必須以 LPA:1\$ 開頭...';

  @override
  String get downloadProfileTitle => '下載設定檔';

  @override
  String get connectingToEuicc => '正在連接 eUICC...';

  @override
  String get gettingChallenge => '正在獲取 eUICC 挑戰值...';

  @override
  String get authenticatingWithSmdp => '正在進行 SM-DP+ 認證...';

  @override
  String get verifyingSignatures => '正在驗證 SM-DP+ 簽名...';

  @override
  String get retrievingMetadata => '正在獲取設定檔元數據...';

  @override
  String get preparingDownload => '正在準備下載...';

  @override
  String get preparingEuicc => '正在準備 eUICC...';

  @override
  String get fetchingProfilePackage => '正在獲取設定檔包...';

  @override
  String installing(Object sent, Object total) {
    return '正在安裝 ($sent / $total 位元組)...';
  }

  @override
  String get finalizing => '正在完成 (更新存儲資訊)...';

  @override
  String get profileInstalledSuccessfully => '設定檔安裝成功！';

  @override
  String get provider => '運營商';

  @override
  String get iccid => 'ICCID';

  @override
  String get plmn => 'PLMN';

  @override
  String get storage => '存儲';

  @override
  String get free => '剩餘';

  @override
  String get nvram => 'NVRAM';

  @override
  String get exportCertificates => '導出證書';

  @override
  String get euiccCert => 'eUICC 證書';

  @override
  String get eumCert => 'EUM 證書';

  @override
  String get enterConfirmationCode => '請輸入運營商要求的確認碼';

  @override
  String get confirmationCodeRequired => '確認碼是必填項';

  @override
  String get download => '下載';

  @override
  String get installationSuccessful => '安裝成功';

  @override
  String get installationSuccessMessage => '設定檔已成功安裝到您的 eUICC。';

  @override
  String get consumed => '已用';

  @override
  String get enableProfileNow => '立即啟用設定檔';

  @override
  String get done => '完成';

  @override
  String get profileEnabledSuccessfully => '設定檔啟用成功';

  @override
  String get enterNewProfileName => '輸入該設定檔的新名稱，以便您更輕鬆地識別它。';

  @override
  String get profileName => '設定檔名稱';

  @override
  String get profileNameHint => '例如：工作出差';

  @override
  String get profileRenamedSuccessfully => '設定檔重命名成功';

  @override
  String get downloadFailed => '下載失敗';

  @override
  String get tryAgain => '重試';

  @override
  String get savedSuccessfully => '保存成功';

  @override
  String get saveCertificate => '保存證書';

  @override
  String get searchingForReaders => '正在搜尋讀卡機...';

  @override
  String get initializationError => '初始化錯誤';

  @override
  String get noReadersFound => '未找到讀取器';

  @override
  String get noReadersFoundMessage => '插入兼容的讀取器或掃描藍牙設備以管理您的 eSIM 配置。';

  @override
  String get scanBle => '掃描藍牙';

  @override
  String get reminderDetails => '提醒詳情';

  @override
  String get profileNotFound => '未找到設定檔';

  @override
  String get resending => '正在重發...';

  @override
  String get noAddressInNotification => '通知數據中沒有地址';

  @override
  String get sentSuccessfully => '發送成功';

  @override
  String get sendFailed => '發送失敗';

  @override
  String get copiedCurl => 'cURL 指令已複製到剪貼簿';

  @override
  String get noAddressToExport => '沒有要匯出的地址';

  @override
  String get noHistoryAvailable => '沒有歷史記錄';

  @override
  String get searchByIccid => '搜尋 ICCID...';

  @override
  String get resendNotification => '重發通知';

  @override
  String get exportAsCurl => '匯出為 cURL';

  @override
  String get viewDetails => '檢視詳情';

  @override
  String get deleteEntry => '刪除條目';

  @override
  String activeReminders(int count) {
    return '$count 個活動的提醒';
  }

  @override
  String get noScheduledReminders => '沒有已排程的提醒';

  @override
  String get remindersAppearWhen => '當您為設定檔添加日期標籤時，提醒會出現在這裡。';

  @override
  String activeTagsCount(int count) {
    return '所有設定檔中共 $count 個活動標籤';
  }

  @override
  String get searchTagsOrProfiles => '搜尋標籤或設定檔...';

  @override
  String get noTagsFound => '未找到標籤';

  @override
  String get addTagsFromProfileMenu => '從設定檔編輯選單添加標籤即可在此處檢視。';

  @override
  String get expired => '已過期';

  @override
  String daysLeft(int count) {
    return '剩餘 $count 天';
  }

  @override
  String hoursLeft(int count) {
    return '剩餘 $count 小時';
  }

  @override
  String get expiresSoon => '即將過期';

  @override
  String get soon => '即將';

  @override
  String get activeTags => '有效標籤';

  @override
  String get addNewTag => '添加新標籤';

  @override
  String get noTagsAssigned => '此配置未分配標籤';

  @override
  String get textTagHint => '文本標籤 (如: 工作, 旅行)';

  @override
  String get addDateExpiryTag => '添加日期/到期標籤';

  @override
  String get addNoteOptional => '添加備註 (可選)';

  @override
  String get add => '添加';

  @override
  String get noteHint => '如: 到期時間, 10GB 等';

  @override
  String get invalidHexString => '無效的十六進制字符串';

  @override
  String get resetToDefaults => '重置為默認值';

  @override
  String get resetToDefaultsSuccess => '已重置為默認值';

  @override
  String get addAidHex => '添加 AID (十六進位)';

  @override
  String get manageAutoNotif => '管理自動通知處理';

  @override
  String get automaticProcessing => '自動處理';

  @override
  String get notifProcessingInfo =>
      '處理通知有助於同步 eUICC 與 SM-DP+ 伺服器（電信商）。刪除已發送的通知可保持卡片存儲空間整潔。';

  @override
  String get enabling => '啟用時';

  @override
  String get afterEnabling => '啟用設定檔後';

  @override
  String get disabling => '禁用時';

  @override
  String get afterDisabling => '禁用設定檔後';

  @override
  String get installation => '安裝時';

  @override
  String get afterDownload => '下載設定檔後';

  @override
  String get deletion => '刪除時';

  @override
  String get afterDeletion => '刪除設定檔後';

  @override
  String get autoSend => '自動發送';

  @override
  String get autoSendSubtitle => '自動發送到伺服器';

  @override
  String get autoRemove => '自動刪除';

  @override
  String get autoRemoveSubtitle => '發送後從卡片中刪除';

  @override
  String get removeWithoutSending => '不發送直接刪除';

  @override
  String get removeWithoutSendingSubtitle => '謹慎使用：伺服器不會收到通知';

  @override
  String get permissionsActive => '權限已激活';

  @override
  String get permissionsRequired => '需要權限';

  @override
  String get appCanSendNotif => '應用程式可以發送系統通知';

  @override
  String get requiredForReminders => '提醒警報需要此權限';

  @override
  String get unsupportedPlatformCheck => '此平台不支援權限檢查。請進行手動測試。';

  @override
  String get couldNotVerifyStatus => '無法驗證狀態。請手動檢查設置。';

  @override
  String get testNotificationTitle => '測試通知';

  @override
  String get seconds => '秒';

  @override
  String get startTest => '開始測試';

  @override
  String get sendingNotif => '正在發送...';

  @override
  String get hostIpLabel => '主機名 / IP';

  @override
  String get portLabel => '連接埠';

  @override
  String get passwordOptionalLabel => '密碼（可選）';

  @override
  String get configuredServers => '已設定的伺服器';

  @override
  String get secureHttps => '安全 (HTTPS)';

  @override
  String get insecureHttp => '不安全 (HTTP)';

  @override
  String get urlCopied => 'URL 已複製';

  @override
  String get serverAddedSuccessfully => '伺服器添加成功';

  @override
  String get authFailedCheckPassword => '身份驗證失敗。請檢查密碼。';

  @override
  String get addNewServer => '添加新伺服器';

  @override
  String get autoLoadRemotes => '自動載入遠端裝置';

  @override
  String get autoLoadRemotesSubtitle => '應用程式啟動時自動連接到已設定的伺服器';

  @override
  String get getRemoCardGitHub => '從 GitHub 獲取 RemoCard';

  @override
  String get instructions => '說明：';

  @override
  String get instruction1 => '1. 在您的安卓裝置上安裝 RemoCard 應用程式。';

  @override
  String get instruction2 => '2. 在每個 RemoCard 應用程式中啟動伺服器。';

  @override
  String get instruction3 => '3. 在此處輸入 IP 地址。';

  @override
  String get instruction4 => '4. 所有遠端 SIM 插槽將出現在裝置列表中。';

  @override
  String get appLogsCopied => '日誌已複製到剪貼簿';

  @override
  String get aramInfoTitle => 'ARA-M 資訊';

  @override
  String get aramInfoSubtitle => '存取規則小應用詳情';

  @override
  String get whatIsAram => '什麼是 ARA-M？';

  @override
  String get aramDescription =>
      '存取規則小應用 (ARA-M) 是 eUICC (eSIM) 和 SIM 卡上的一種機制，它定義了哪些應用程式被允許管理設定檔或執行低級操作。如果應用程式的哈希值不在卡片的 ARA-M 允許列表中，安卓系統將阻止存取，導致「存取被拒絕」錯誤。';

  @override
  String get appCertHashes => '應用程式證書哈希';

  @override
  String get aramHashInstruction =>
      '為了向此應用程式授予存取權限，您可能需要將以下 SHA-1 證書哈希添加到卡片的 ARA-M 規則中。此哈希值對您當前應用程式組建的證書是唯一的。';

  @override
  String get aramSigningHistoryInstruction =>
      '為相容不同的 Android 版本，請將下方所有 SHA-1 證書雜湊新增到卡片的 ARA-M 規則中。應用簽名金鑰升級後，不同的 Android 版本可能會校驗已驗證簽名歷史中的不同證書。';

  @override
  String get certSha1Hash => '證書 SHA-1 哈希';

  @override
  String get unavailable => '不可用';

  @override
  String get troubleshooting => '故障排除';

  @override
  String get troubleStep1 => '確保您使用了正確的讀卡機。';

  @override
  String get troubleStep2 => '如果使用實體卡，請檢查它是測試卡還是生產卡（生產卡通常鎖定 ARA-M）。';

  @override
  String get troubleStep3 => '上述哈希值取決於您使用的是應用程式的偵錯版、正式版還是特權 (Magisk) 版。';

  @override
  String get troubleStep4 => '考慮使用可以繞過某些安卓 API 限制的特權 (Magisk) 組建版。';

  @override
  String get hashCopied => '哈希已複製到剪貼簿';

  @override
  String get aidCopied => 'AID 已複製到剪貼簿';

  @override
  String get lastSeen => '最後出現';

  @override
  String get unknownProvider => '未知運營商';

  @override
  String get unknownProfile => '未知配置';

  @override
  String get tags => '標籤';

  @override
  String get noTags => '無標籤';

  @override
  String records(int count) {
    return '$count 條記錄';
  }

  @override
  String get bytes => '位元組';

  @override
  String get responseCode => '響應代碼';

  @override
  String get responseBody => '響應體';

  @override
  String get type => '類型';

  @override
  String profileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 個設定檔',
      one: '1 個設定檔',
    );
    return '$_temp0';
  }

  @override
  String get isdrAids => 'ISD-R AID';

  @override
  String get configureDefaultAids => '配置默認應用 ID';

  @override
  String get addAidHexHint => '添加 AID (十六進制)';

  @override
  String get notificationProcessing => '通知設置';

  @override
  String get manageAutoNotification => '管理自動通知處理';

  @override
  String get notificationProcessingHelp =>
      '處理通知有助於您的 eUICC 與 SM-DP+ 服務器（運營商）之間的同步。刪除已發送的通知可以保持卡存儲清潔。';

  @override
  String get notificationProcessingTimings => '處理時機';

  @override
  String get notificationProcessingTimingsHelp =>
      '選擇自動處理通知的時機。部分涉及安全的關鍵時機僅在啟用開發者模式後才能關閉。';

  @override
  String get afterEnablingProfile => '啟用配置後';

  @override
  String get afterDisablingProfile => '禁用配置後';

  @override
  String get afterProfileDownload => '下載配置後';

  @override
  String get afterProfileDeletion => '刪除配置後';

  @override
  String get initialLoad => '初次載入';

  @override
  String get processNotificationsOnInitialLoad => '設定檔載入完成後處理通知';

  @override
  String get afterSwitchingProfile => '切換設定檔後';

  @override
  String get processNotificationsAfterSwitchingProfile => '啟用或停用設定檔後處理通知';

  @override
  String get beforeProfileDownload => '下載設定檔前';

  @override
  String get processNotificationsBeforeProfileDownload => '開始下載設定檔前處理通知';

  @override
  String get afterProfileInstalled => '設定檔安裝後';

  @override
  String get processNotificationsAfterProfileInstalled => '設定檔安裝完成後處理通知';

  @override
  String get processNotificationsAfterProfileDeletion => '刪除設定檔後處理通知';

  @override
  String get developerModeRequiredToDisableTiming => '啟用開發者模式後才能關閉此時機。';

  @override
  String get sendToServerAutomatically => '自動發送到服務器';

  @override
  String get removeFromCardAfterSending => '發送後從卡中刪除';

  @override
  String get removeWithoutSendingCaution => '請謹慎使用：服務器將不會收到通知';

  @override
  String get reminderSettings => '提醒設置';

  @override
  String get appCanSendNotifications => '應用可以發送系統通知';

  @override
  String get requiredForReminderAlerts => '接收提醒通知所需';

  @override
  String get enable => '啟用';

  @override
  String get permissionCheckNotSupported => '此平臺不支持權限檢查。請進行手動測試。';

  @override
  String get testNotification => '測試通知';

  @override
  String get notificationsDisabledMessage => '通知已禁用。請在系統設置中啟用它們以接收提醒。';

  @override
  String get openSettings => '打開設置';

  @override
  String get applicationLogs => '應用日誌';

  @override
  String get refreshReload => '刷新/重新加載';

  @override
  String get toggleAutoScroll => '切換自動滾動';

  @override
  String get refreshDevices => '刷新設備';

  @override
  String get scanBluetooth => '掃描藍牙';

  @override
  String get lessThan1Kb => '< 1 KB';

  @override
  String get connectionFailed => '連接失敗';

  @override
  String get downloadRemoCard => '下載 RemoCard';

  @override
  String get remoCardAndroidApp => 'Android 遠程控制器應用';

  @override
  String get resentSuccessfully => '重發成功';

  @override
  String get resendFailed => '重發失敗';

  @override
  String get eid => 'EID';

  @override
  String get seq => '序列號';

  @override
  String get date => '日期';

  @override
  String errorWithDetails(String error) {
    return '錯誤: $error';
  }

  @override
  String exportFailed(String error) {
    return '導出失敗: $error';
  }

  @override
  String get sasAccreditation => 'SAS 認證';

  @override
  String get firmwareVersion => '韌體版本';

  @override
  String get beeSimFirmwareAction => '更新 BeeSIM 韌體';

  @override
  String get beeSimFirmwareTitle => 'BeeSIM 韌體更新';

  @override
  String get beeSimFirmwareWarning =>
      'BeeSIM 有可用的韌體更新。更新完成前請保持卡片供電、藍牙連接以及應用處於開啟狀態。中斷更新可能導致卡片暫時無法使用。';

  @override
  String get beeSimFirmwareConfirm => '更新韌體';

  @override
  String get platformSupport => '平台支持';

  @override
  String get rspVersion => 'RSP 版本';

  @override
  String get bppVersion => 'BPP 版本';

  @override
  String get gpVersion => 'GlobalPlatform 版本';

  @override
  String get certInfrastructure => '證書基礎結構';

  @override
  String get configuredAddresses => '已配置的地址';

  @override
  String get defaultSmdpAddress => '預設 SM-DP+';

  @override
  String get rootDsAddress => '根 SM-DS';

  @override
  String get euiccSignCi => 'eUICC 簽名 CI';

  @override
  String get euiccVerifyCi => 'eUICC 驗證 CI';

  @override
  String get none => '無';

  @override
  String keysCount(int count) {
    return '$count 個金鑰';
  }

  @override
  String get state => '狀態';

  @override
  String get profileClass => '類別';

  @override
  String get aid => 'AID';

  @override
  String get euiccSpecifications => 'eUICC 規格';

  @override
  String get sending => '正在發送...';

  @override
  String get failedToSaveTags => '儲存標籤失敗';

  @override
  String get note => '備註';

  @override
  String get notificationDetails => '通知詳情';

  @override
  String get unknown => '未知';

  @override
  String get status => '狀態';

  @override
  String get sent => '已發送';

  @override
  String get pending => '待處理';

  @override
  String get notifTypeInstall => '安裝';

  @override
  String get notifTypeDelete => '刪除';

  @override
  String get notifTypeEnable => '啟用';

  @override
  String get notifTypeDisable => '停用';

  @override
  String get notifTypeRpmEnable => 'RPM 啟用';

  @override
  String get notifTypeRpmDisable => 'RPM 停用';

  @override
  String get notifTypeRpmDelete => 'RPM 刪除';

  @override
  String get notifTypeLoadRpm => '載入 RPM';

  @override
  String confirmDeleteNotification(int seq) {
    return '您確定要刪除通知 #$seq 嗎？';
  }

  @override
  String get notificationRemoved => '通知已移除';

  @override
  String failedToRemove(String error) {
    return '移除失敗: $error';
  }

  @override
  String get curlCopied => '已將 cURL 命令複製到剪貼簿';

  @override
  String failedToGenerateCurl(String error) {
    return '生成 cURL 失敗: $error';
  }

  @override
  String get noNotificationAddress => '無可用通知地址';

  @override
  String get sendingNotification => '正在傳送通知...';

  @override
  String get notifSentSuccessfully => '通知傳送成功';

  @override
  String get failedToSendNotification => '傳送通知失敗';

  @override
  String errorSendingNotification(String error) {
    return '傳送通知時出錯: $error';
  }

  @override
  String pendingCount(int count) {
    return '$count 條待處理';
  }

  @override
  String get currentReader => '目前讀卡機';

  @override
  String get errorLoadingNotifications => '載入通知時出錯';

  @override
  String get allCaughtUp => '您已處理完所有內容';

  @override
  String get sequence => '序列號';

  @override
  String get operation => '操作';

  @override
  String get profileNameLabel => '設定檔名稱';

  @override
  String get failedToSend => '傳送失敗';

  @override
  String get onCard => '卡內';

  @override
  String get sendNotification => '傳送通知';

  @override
  String get deleteNotification => '刪除通知';

  @override
  String get noNotifications => '無通知';

  @override
  String get batchDownloadTitle => '批次下載';

  @override
  String get batchDownloadHint => '在此貼上多個 LPA 代碼（每行一個，最多 20 個）';

  @override
  String foundLpaCodes(int count) {
    return '找到 $count 個 LPA 程式碼';
  }

  @override
  String get startBatch => '開始批次任務';

  @override
  String get noLpaCodesFound => '未找到有效的 LPA 程式碼';

  @override
  String get insufficientSpaceStoppingBatch => '空間不足。正在停止批次下載。';

  @override
  String get exportCsv => '匯出為 CSV';

  @override
  String get exportedSuccessfully => '匯出成功';

  @override
  String get exportResults => '匯出結果';

  @override
  String get lpa => 'LPA';

  @override
  String get smdp => 'SM-DP+';

  @override
  String get confirmationCode => '確認碼';

  @override
  String get size => '大小';

  @override
  String get message => '內容';

  @override
  String get remainingSpace => '剩餘空間';

  @override
  String get stopBatch => '停止批次';

  @override
  String get stopping => '正在停止...';

  @override
  String get remove => '移除';

  @override
  String get updateAvailable => '發現更新';

  @override
  String updateAvailableSubtitle(String appName, String version, String build) {
    return '$appName 的新版本已釋出 (v$version b$build)。現在更新嗎？';
  }

  @override
  String get updateAction => '更新';

  @override
  String get later => '稍後';

  @override
  String get changelog => '更新日誌';

  @override
  String get sortBy => '排序方式';

  @override
  String get sortIccid => 'ICCID';

  @override
  String get sortCountry => '國家/地區';

  @override
  String get sortAscending => '升序';

  @override
  String get sortDescending => '降序';

  @override
  String get searchProfiles => '搜尋設定檔...';

  @override
  String get noProfilesMatch => '沒有符合搜尋條件的設定檔。';

  @override
  String get sortDefault => '預設';

  @override
  String get sortNickname => '暱稱';

  @override
  String get showProfileSearch => '顯示設定檔搜尋';

  @override
  String get showProfileSearchSubtitle => '在設定檔列表中顯示搜尋和排序欄';

  @override
  String get noReaderFound => '找不到讀卡機。請連接您的 eUICC 轉接器。';

  @override
  String get readyToInstallProfile => '準備安裝設定檔。';

  @override
  String get downloadHere => '在此下載';

  @override
  String get manage => '管理';

  @override
  String get buyCard => '卡片';

  @override
  String get buyData => '數據';

  @override
  String get selectDevice => '選擇裝置';

  @override
  String get selectReaderTitle => '選擇卡片';

  @override
  String get authorizeSigning => '授權簽名';

  @override
  String get signingDescription => '網站正在請求您的 eUICC 進行安全簽名。';

  @override
  String get smdpAddress => 'SM-DP+ 地址';

  @override
  String get sign => '簽名';

  @override
  String profilesInstalled(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 設定檔已安裝',
      one: '已安裝1個設定檔',
    );
    return '$_temp0';
  }

  @override
  String get estimatedDownloadSize => '預估下載大小';

  @override
  String get phoneFormatInternationalOnly => '僅 E.164 國際格式';

  @override
  String get phoneFormatInternationalAndMobile => '國際與移動格式';

  @override
  String get phoneFormatInternationalAndAll => '國際與國內格式';

  @override
  String get phoneFormatOff => '關閉';

  @override
  String get settings_item_unit_b => '位元組';

  @override
  String get settings_item_unit_kb => 'kB（1,000 位元組）';

  @override
  String get settings_item_unit_kib => 'kiB（1,024 位元組）';

  @override
  String get settings_item_unit_adaptive_si => 'B / kB 自適應';

  @override
  String get settings_item_unit_adaptive_bi => 'B / kiB 自適應';

  @override
  String get insufficientStorageWarning => '可用空間不足，安裝可能會失敗。';

  @override
  String get estimateProfileSize => '估計配置文件大小';

  @override
  String get estimateProfileSizeSubtitle => '在下載前估計配置文件元數據的大小';

  @override
  String get customize => '自訂';

  @override
  String get customizeDescription => '為您的寫卡機指定新的 6 位十六進位制名稱和密碼。';

  @override
  String get customizeSuccess => '寫卡機已自訂。請重新配對裝置。';

  @override
  String customizeFailed(String error) {
    return '自訂寫卡機失敗：$error';
  }

  @override
  String get defaultPasswordWillChangeTitle => '預設密碼將被更改';

  @override
  String defaultPasswordWillChangeMessage(String password) {
    return '此裝置正使用預設密碼連接。重新命名後密碼將變為 $password。請在重新連接前儲存該密碼。';
  }

  @override
  String get savedBleDevices => '曾連接的 BLE 裝置';

  @override
  String get savedBleDevicesSubtitle => '檢視儲存在本裝置上的裝置名稱和密碼';

  @override
  String get savedBleDevicesDescription => '每條記錄都是本地儲存的 NBLESim 密碼，預設密碼也會被儲存。';

  @override
  String get noSavedBleDevices => '沒有曾連接的 BLE 裝置。';

  @override
  String get deviceName => '裝置名稱';

  @override
  String get success => '成功';

  @override
  String get devicePasswordHint => '6 個十六進位制字元或密碼字串';

  @override
  String get sixHexChars => '6 個十六進位制字元';

  @override
  String get database => '資料庫';

  @override
  String exportSuccess(String path) {
    return '資料庫已匯出到: $path';
  }

  @override
  String get importDatabase => '匯入資料庫';

  @override
  String get importDatabaseSubtitle => '從另一個資料庫檔案合併行';

  @override
  String get importDatabaseDialogTitle => '選擇要匯入的資料庫檔案';

  @override
  String get importDatabaseTitle => '匯入資料庫';

  @override
  String get importDatabaseContent =>
      '這將把所選資料庫中的行合併到您目前的資料庫。使用相同鍵的現有行將被覆蓋。是否繼續？';

  @override
  String get import => '匯入';

  @override
  String get importSuccess => '資料庫匯入成功';

  @override
  String importFailed(String error) {
    return '匯出資料庫失敗: $error';
  }

  @override
  String get resetDatabase => '重置資料庫';

  @override
  String get resetDatabaseSubtitle => '清除所有應用資料並重啟';

  @override
  String get resetDatabaseTitle => '重置應用資料庫';

  @override
  String get resetDatabaseContent => '這將完全刪除所有本地儲存的資料、設定檔和日誌。應用程式將關閉。您確定要繼續嗎？';

  @override
  String get deleteDatabase => '刪除資料庫';

  @override
  String resetFailed(String error) {
    return '重置資料庫失敗: $error';
  }

  @override
  String get deviceImei => '裝置 IMEI (TAC)';

  @override
  String get deviceImeiSubtitle => '用於設定檔下載';

  @override
  String get editDeviceImei => '編輯裝置 IMEI';

  @override
  String get editDeviceImeiInfo => '輸入 16 位數 (8 位元組)。標準 IMEI 以 35 開始。';

  @override
  String get imeiDigits => 'TAC 或 IMEI 數字';

  @override
  String get importAction => '匯入';

  @override
  String get transferTitle => '轉移 eSIM';

  @override
  String get transferAction => '轉移到此裝置';

  @override
  String get transferCheckingEligibility => '正在檢查資格…';

  @override
  String get transferReadingSource => '正在讀取源 SIM 卡…';

  @override
  String get transferContactingCarrier => '正在聯絡電信商…';

  @override
  String get transferIneligibleReader =>
      '此設定檔無法在該讀卡機上轉移。此處無法存取源 SIM 卡的認證（EAP-AKA）。';

  @override
  String get transferNoEntitlement =>
      '未找到該設定檔的電信商轉移設定檔。您可以手動輸入 entitlement 伺服器。';

  @override
  String transferSourceCarrier(String carrier) {
    return '源電信商：$carrier';
  }

  @override
  String get transferConfirmTitle => '要轉移此訂閱嗎？';

  @override
  String get transferConfirmBody =>
      '電信商會將此訂閱重新簽發到此 eUICC 上。作為轉移的一部分，源設定檔可能會被刪除。';

  @override
  String get transferStart => '開始轉移';

  @override
  String get transferDownloadingProfile => '正在下載已轉移的設定檔…';

  @override
  String get transferDeleteSourceTitle => '刪除源設定檔';

  @override
  String transferDeleteSourceBody(String iccid) {
    return '電信商要求在啟用前刪除源設定檔 $iccid。現在刪除嗎？';
  }

  @override
  String get transferDeleteSourceConfirm => '刪除並繼續';

  @override
  String get transferUserInputSubmit => '提交';

  @override
  String get transferAccept => '接受';

  @override
  String get transferReject => '拒絕';

  @override
  String get transferPendingActivation => '電信商仍在啟用此訂閱，稍後即可完成；您可以關閉此頁面，稍後再檢視。';

  @override
  String get transferDismissed => '電信商已拒絕此次轉移。';

  @override
  String get transferDelayedDownload =>
      '電信商將稍後下發該設定檔。安裝完成後，請輸入已安裝的 ICCID 以結束流程。';

  @override
  String get transferInstalledIccid => '已安裝的 ICCID';

  @override
  String get transferSuccess => '轉移完成';

  @override
  String transferFailed(String error) {
    return '轉移失敗：$error';
  }

  @override
  String get transferManualServerTitle => 'Entitlement 伺服器（高階）';

  @override
  String get transferManualServerHint => 'https://entitlement.example.com';

  @override
  String get transferEnablingSource => '正在準備源設定檔…';

  @override
  String get transferClose => '關閉';

  @override
  String get transferContinue => '繼續';

  @override
  String get transferSmdsDiscovering => '正在透過 SM-DS 發現設定檔…';

  @override
  String get transferSmdsNoProfiles => '未透過 SM-DS 發現待處理的設定檔。';

  @override
  String get transferSelectProfile => '選擇要下載的設定檔';

  @override
  String get discoverProfiles => '發現設定檔（SM-DS）';

  @override
  String get discoveringProfiles => '正在發現設定檔…';

  @override
  String get discoveryNoProfiles => '未透過 SM-DS 發現待處理的設定檔。';

  @override
  String get transferSmdsServerTitle => 'SM-DS 伺服器';

  @override
  String transferProfileOnServer(String eventId, String address) {
    return '$address 上的 $eventId';
  }

  @override
  String get downloadBusyCannotLeave => '請等待目前操作完成後再離開。';

  @override
  String get qrtrReaderTitle => '高通基頻直通 (QRTR)';

  @override
  String get qrtrReaderSubtitle => '透過高通底層基頻協定直連卡片（需 Shizuku 授權）';

  @override
  String get voWifiCallHistory => '通話紀錄';

  @override
  String get voWifiRefreshCallHistory => '重新整理通話紀錄';

  @override
  String get voWifiKeypad => '撥號盤';

  @override
  String get voWifiAllCalls => '全部通話';

  @override
  String get voWifiMissed => '未接來電';

  @override
  String get voWifiCouldNotLoadCallHistoryPullDownToRetry => '無法載入通話紀錄，請下拉重試。';

  @override
  String get voWifiNoCallHistoryYet => '尚無通話紀錄';

  @override
  String get voWifiCompleted => '已結束';

  @override
  String get voWifiInCall => '通話中';

  @override
  String get voWifiFailed => '呼叫失敗';

  @override
  String get voWifiDeclinedBusy => '已拒接 / 忙線';

  @override
  String get voWifiNotAnswered => '無人接聽';

  @override
  String get voWifiInterruptedFinalStateUnknown => '連線中斷 · 最終狀態未知';

  @override
  String get voWifiConnecting => '正在接通';

  @override
  String get voWifiIncoming => '呼入';

  @override
  String get voWifiOutgoing => '呼出';

  @override
  String get voWifiUnknownCaller => '未知號碼';

  @override
  String get voWifiDuration => '通話時長';

  @override
  String get voWifiUseNumberInDialer => '填入撥號盤';

  @override
  String get voWifiFilterMessages => '篩選簡訊';

  @override
  String get voWifiAll => '全部';

  @override
  String get voWifiInbox => '收件匣';

  @override
  String get voWifiSent => '已傳送';

  @override
  String get voWifiUnhideToSearch => '解除隱私遮罩後可搜尋';

  @override
  String get voWifiSearch => '搜尋簡訊或號碼';

  @override
  String get voWifiNewMessage => '新增簡訊';

  @override
  String get voWifiMessages => '簡訊匣';

  @override
  String get voWifiCouldNotLoadMessagesPullDownToRetry => '無法載入簡訊紀錄，請下拉重試。';

  @override
  String get voWifiNoConversations => '尚無簡訊會話';

  @override
  String get voWifiNoReceivedMessagesYet => '尚無收到的簡訊';

  @override
  String get voWifiNoSentMessagesYet => '尚無已傳送的簡訊';

  @override
  String get voWifiConnectWiFiCallingAndKeepTheAppIn =>
      '連線 Wi-Fi 通話並保持背景常駐或前景在線，即可接收來電與簡訊。';

  @override
  String get voWifiMessageHidden => '簡訊內容已遮罩隱藏';

  @override
  String get voWifiYesterday => '昨天';

  @override
  String get voWifiConversations => '會話檢視';

  @override
  String get voWifiReply => '回覆';

  @override
  String get voWifiReceived => '已接收';

  @override
  String get voWifiSubmittedDeliveryUnconfirmed => '已提交至網路，送達回執未確認';

  @override
  String get voWifiSubmitting => '正在提交…';

  @override
  String get voWifiRecents => '最近通話';

  @override
  String get voWifiCall => '呼叫';

  @override
  String get voWifiDeleteDigit => '退格刪除';

  @override
  String get voWifiIdle => '閒置';

  @override
  String get voWifiCalling => '正在呼叫';

  @override
  String get voWifiRinging => '正在響鈴';

  @override
  String get voWifiIncomingCall => '來電呼入';

  @override
  String get voWifiEndingCall => '正在掛斷';

  @override
  String get voWifiCallEnded => '通話已結束';

  @override
  String get voWifiDeclined => '已拒接';

  @override
  String get voWifiBusy => '對方忙線';

  @override
  String get voWifiSubmitted => '已提交';

  @override
  String get voWifiWiFiCalling => 'Wi-Fi 通話';

  @override
  String get voWifiDial => '撥號';

  @override
  String get voWifiBack => '返回';

  @override
  String get voWifiConnectionSettings => '連線參數設定';

  @override
  String get voWifiConnectionOverview => '連線總覽';

  @override
  String get voWifiOverview => '總覽';

  @override
  String get voWifiRecentCalls => '最近通話';

  @override
  String get voWifiIncomingOutgoingAndMissed => '包含呼入、呼出與未接來電';

  @override
  String get voWifiGroupedBySIMAndNumber => '依 SIM 卡與對方號碼聚合會話';

  @override
  String get voWifiUSBCCIDSmartCardReader => 'USB CCID 智慧卡讀卡器';

  @override
  String get voWifiBluetoothSIMReader => '藍牙 SIM 讀卡器';

  @override
  String get voWifiMyNumber => '本機號碼';

  @override
  String get voWifiCopied => '已複製';

  @override
  String get voWifiCopyMyNumber => '複製本機號碼';

  @override
  String get voWifiTheCarrierHasNotSuppliedAPhoneNumber => '電信商未在卡片中寫入本機號碼';

  @override
  String get voWifiConnectionDetails => '連線詳情';

  @override
  String get voWifiStoppingWiFiCalling => '正在中斷 Wi-Fi 通話…';

  @override
  String get voWifiPleaseWait => '請稍候…';

  @override
  String get voWifiStopWiFiCalling => '中斷 Wi-Fi 通話';

  @override
  String get voWifiConnect => '連線 Wi-Fi 通話';

  @override
  String get voWifiCarrierSettingsAreDetectedFromTheActiveSIM =>
      '已從目前啟用 SIM 卡自動識別電信商參數';

  @override
  String get voWifiEPDGHostOptional => 'ePDG 伺服器位址（選填）';

  @override
  String get voWifiProxyURLOptional => '代理位址 URL（選填）';

  @override
  String get voWifi127001RefersToThisIPhoneNot =>
      '127.0.0.1 指向目前手機本機；若需使用電腦上的代理，請填寫該電腦的區域網路 IP 位址。';

  @override
  String get voWifiIMEIOptional => '自訂 IMEI（選填）';

  @override
  String get voWifiStopWiFiCallingBeforeManagingProfilesOrChanging =>
      '管理 eSIM 卡片或切換讀卡器前，請先中斷 Wi-Fi 通話。';

  @override
  String get voWifiCallsUseTheIPhoneSystemCallScreenReaderSMS =>
      '語音來電支援系統通話通知與應用程式內接聽；讀卡器簡訊獨立儲存於本機加密庫中，不寫入系統簡訊。網路切換或返回前景時會自動巡檢隧道並按需重連；強行結束程序會中斷會話，重新開啟後請手動重連。';

  @override
  String get voWifiPhoneNumber => '電話號碼';

  @override
  String get voWifiCountryCodeAndNumber => '+國碼與電話號碼';

  @override
  String get voWifiHideKeyboard => '收起鍵盤';

  @override
  String get voWifiCalls => '語音通話';

  @override
  String get voWifiReadyForIncomingCallsSystemAnswerDecline =>
      '已就緒可接聽來電 · 支援通知列接聽 / 拒接';

  @override
  String get voWifiConnectWiFiCallingToReceiveCalls => '連線 Wi-Fi 通話後即可接聽來電';

  @override
  String get voWifiCallHistoryCouldNotBeSavedOnThisDevice => '無法在此裝置上儲存通話紀錄';

  @override
  String get voWifiIncomingOutgoingAndMissedCalls => '呼入、呼出與未接通話紀錄';

  @override
  String get voWifiAllMessages => '全部簡訊';

  @override
  String get voWifiYourRecentReaderMessagesWillAppearHere =>
      '最近透過讀卡器收發的簡訊將顯示於此處。';

  @override
  String get voWifiStoredOnThisDeviceSubmittedMessagesAreNotConfirmed =>
      '僅儲存於本機；已提交簡訊不保證電信商送達回執。';

  @override
  String get voWifiMessage => '簡訊內容';

  @override
  String get voWifiWriteAMessage => '輸入簡訊內容…';

  @override
  String get voWifiSending => '傳送中…';

  @override
  String get voWifiSendSMS => '傳送簡訊';

  @override
  String get voWifiTo => '收件方';

  @override
  String get voWifiFrom => '寄件方';

  @override
  String get voWifiAudioConnected => '語音媒體已連通';

  @override
  String get voWifiAnswer => '接聽';

  @override
  String get voWifiDecline => '拒接';

  @override
  String get voWifiHangUp => '掛斷';

  @override
  String get voWifiReader => '讀卡通道';

  @override
  String get voWifiReady => '已就緒';

  @override
  String get voWifiComplete => '已完成';

  @override
  String get voWifiFailed2 => '失敗';

  @override
  String get voWifiInProgress => '進行中';

  @override
  String get voWifiWaiting => '等待中';

  @override
  String get voWifiWiFiCallingConnectionProgress => 'Wi-Fi 通話交握進度';

  @override
  String get voWifiCheckingConnection => '正在檢查連線狀態…';

  @override
  String get voWifiReadingTheActiveSIM => '正在讀取啟用 SIM 卡鑑權資訊…';

  @override
  String get voWifiPreparingEPDGNetworkPath => '正在準備 ePDG 網路路由…';

  @override
  String get voWifiWaitingForTheFirstEPDGResponse => '正在等待 ePDG 首次回應…';

  @override
  String get voWifiWaitingForCarrierAuthentication => '正在等待電信商身分鑑權…';

  @override
  String get voWifiRespondingToCarrierIdentityRequest => '正在回應電信商身分識別請求…';

  @override
  String get voWifiProcessingSIMAKAAuthentication => '正在執行 SIM AKA 雙向鑑權…';

  @override
  String get voWifiWaitingForCarrierAuthenticationResult => '正在等待電信商鑑權結果…';

  @override
  String get voWifiConfirmingTheAuthenticatedTunnel => '正在確認已驗證的加密隧道…';

  @override
  String get voWifiPreparingTheEncryptedTunnel => '正在初始化 IPSec 加密隧道…';

  @override
  String get voWifiConnectingToTheCarrierEPDG => '正在連線電信商 ePDG 閘道…';

  @override
  String get voWifiRegisteringWithIMS => '正在向電信商 IMS 核心網註冊…';

  @override
  String get voWifiIMSRegistered => 'IMS 已註冊在線';

  @override
  String get voWifiWaitingForIMSRegistration => '正在等待 IMS 註冊完成…';

  @override
  String get voWifiConnectionInterruptedRetrying => '連線中斷，正在自動重連…';

  @override
  String get voWifiConnectionFailed => 'Wi-Fi 通話連線失敗';

  @override
  String get voWifiSessionStoppedWhileTheAppWasInTheBackground =>
      '應用程式處於背景期間會話已停止';

  @override
  String get voWifiDisconnected => '未連線';

  @override
  String get voWifiReadyToConnectWithTheActiveSIM => '已就緒，可使用目前啟用 SIM 卡發起連線';

  @override
  String get voWifiShowSensitiveInformation => '顯示完整號碼與內文';

  @override
  String get voWifiHideSensitiveInformation => '隱藏敏感號碼與內文';

  @override
  String get voWifiTheActionCouldNotBeCompletedTryAgain => '操作未能完成，請重試。';

  @override
  String get voWifiSpeaker => '擴音';

  @override
  String get voWifiMute => '靜音';

  @override
  String get voWifiHideKeypad => '收起撥號盤';

  @override
  String get voWifiEndCall => '結束通話';

  @override
  String get voWifiDeleteRecords => '確認刪除紀錄？';

  @override
  String get voWifiCancel => '取消';

  @override
  String get voWifiDelete => '刪除';

  @override
  String get voWifiCouldNotUpdateRecordsTryAgain => '無法更新紀錄，請重試。';

  @override
  String get voWifiDone => '完成';

  @override
  String get voWifiEdit => '批次管理';

  @override
  String get voWifiDeselectAll => '取消全選';

  @override
  String get voWifiSelectAll => '全選';

  @override
  String get voWifiDeleteSelected => '刪除所選';

  @override
  String get voWifiRead => '標記已讀';

  @override
  String voWifiDeleteRecordCount(int count) {
    return '確定從本機刪除所選的 $count 筆紀錄？此操作無法復原。';
  }

  @override
  String voWifiSelectedRecordCount(int count) {
    return '已選擇 $count 筆紀錄';
  }

  @override
  String get voWifiIMEIMustContain15Digits => 'IMEI 必須為 15 位純數字';

  @override
  String get voWifiIMEIMustHave15DigitsAndAValidCheck =>
      'IMEI 必須為 15 位數字且通過 Luhn 檢查碼驗證';

  @override
  String get voWifiCouldNotSaveWiFiCallingSettings => '無法儲存 Wi-Fi 通話設定';

  @override
  String get voWifiTheNativeWiFiCallingEngineIsUnavailableIn =>
      '目前建置版本未內建原生 Wi-Fi 通話引擎';

  @override
  String get voWifiCallKitRejectedTheTransactionBecauseTheAppNeedsThe =>
      '系統通話服務拒絕了該請求，請確認背景通話權限已開啟。';

  @override
  String get voWifiAWiFiCallingSessionIsAlreadyActive => '已有正在執行的 Wi-Fi 通話會話';

  @override
  String get voWifiThisReaderDoesNotSupportWiFiCalling => '目前讀卡通道不支援 Wi-Fi 通話';

  @override
  String get voWifiConnectThisReaderInManageBeforeStartingWiFi =>
      '請先在卡片管理頁連線此讀卡器，再啟動 Wi-Fi 通話';

  @override
  String get voWifiTheSIMReaderDisconnected => 'SIM 讀卡器連線已中斷';

  @override
  String get voWifiTheActiveSIMDidNotProvideAnIMSI => '目前啟用 SIM 卡未傳回有效的 IMSI';

  @override
  String get voWifiWiFiCallingIsNotReady => 'Wi-Fi 通話尚未就緒';

  @override
  String get voWifiIMSMessagingIsNotRegistered => 'IMS 簡訊通道尚未完成註冊';

  @override
  String get voWifiSIMSessionChanged => 'SIM 卡會話已變更';

  @override
  String get voWifiSIMSessionHasEnded => 'SIM 卡會話已結束';

  @override
  String get voWifiSIMSessionWasCancelled => 'SIM 卡會話已取消。';

  @override
  String get voWifiIncomingSMSCouldNotBeSavedOnThisDevice => '收到的簡訊無法儲存至本機儲存空間';

  @override
  String get voWifiMicrophonePermissionIsRequiredToMakeACall =>
      '發起語音通話前需要授予麥克風權限。';

  @override
  String get voWifiOpenTheAppToConnectVoWiFi => '請開啟應用程式以連線 Wi-Fi 通話。';

  @override
  String get voWifiStopTheCurrentVoWiFiSessionBeforeConnecting =>
      '發起新連線前，請先中斷目前 Wi-Fi 通話會話。';

  @override
  String get voWifiConnectionCancelled => '連線已取消。';

  @override
  String get voWifiTheSIMReaderDidNotAnswerWithin30Seconds =>
      'SIM 讀卡器在 30 秒內未回應。';

  @override
  String get voWifiNewWiFiSMS => '收到新 Wi-Fi 簡訊';

  @override
  String get voWifiOpenToReadYourMessage => '點按開啟應用程式查看完整簡訊。';

  @override
  String get voWifiReaderInUse => 'Wi-Fi 通話正在佔用讀卡器，請先中斷後再管理卡片。';

  @override
  String get voWifiCouldNotConfirmConnectionState => '無法確認目前 Wi-Fi 通話連線狀態';

  @override
  String get voWifiCannotCorrectSIMCommandLength => '無法自動修正 SIM APDU 指令長度';

  @override
  String get voWifiIncompleteSIMResponse => 'SIM 卡傳回的回應資料不完整';

  @override
  String get voWifiInvalidSIMCommandBatch => '無效的 SIM 批次指令請求';

  @override
  String get voWifiInvalidSIMCommandBatchSize => 'SIM 批次指令數量超出限制';

  @override
  String get voWifiInvalidSIMCommandEncoding => '無效的 SIM 指令編碼格式';

  @override
  String get voWifiInvalidWiFiCallingResponse => '無效的 Wi-Fi 通話引擎回應';

  @override
  String get voWifiInvalidIncomingSMSSegments => '入站簡訊分片格式無效';

  @override
  String get voWifiSIMResponseExceedsSizeLimit => 'SIM 卡回應資料超出長度限制';

  @override
  String get voWifiTheSIMReaderDidNotReconnectPleaseRetry =>
      'SIM 讀卡器未能自動重連，請手動重試。';

  @override
  String get voWifiTheSIMReaderDisconnectedReconnectItAndTryWi =>
      'SIM 讀卡器已中斷，請重新連線讀卡器後再試 Wi-Fi 通話。';

  @override
  String get voWifiTheNativeEngineReportedAnError => '原生 Wi-Fi 通話引擎回報異常';

  @override
  String get voWifiTooManySIMResponseContinuations => 'SIM 卡分段回應次數過多';

  @override
  String get voWifiUnknownWiFiCallingCallback => '收到未知的 Wi-Fi 通話回呼事件';

  @override
  String voWifiSimStatus(String status) {
    return 'SIM 狀態 $status';
  }

  @override
  String get adbBridgeTitle => '透過電腦 ADB 連線';

  @override
  String get adbBridgeSubtitle => '透過一次性 ADB 工作階段直連卡片 — 免 Root、免 Shizuku';

  @override
  String get adbBridgeDescription =>
      '存取本機 SIM/eUICC 通道需要系統信任的呼叫身分，一般應用程式預設無此權限，而電腦可透過 ADB 以 shell 身分啟動臨時橋接助手。\n\n將手機連接電腦並開啟 USB 偵錯後，點選開始連線，複製下方指令並在倒數時間內於電腦終端機執行。請保持該終端機視窗開啟（關閉即結束工作階段）；重新啟動手機或更新應用程式後需重新連線。';

  @override
  String get adbBridgeStart => '開始連線';

  @override
  String get adbBridgeRestart => '重新開始連線';

  @override
  String get adbBridgeDisconnect => '中斷連線';

  @override
  String get adbBridgeCopy => '複製 ADB 指令';

  @override
  String get adbBridgeCopied => '指令已複製';

  @override
  String get adbBridgeConnected => '已連線';

  @override
  String get adbBridgeWaiting => '正在等待電腦端執行…';

  @override
  String get adbBridgeDisconnected => '未連線';

  @override
  String adbBridgeWindow(int seconds) {
    return '請在 $seconds 秒內於電腦終端機執行該指令。';
  }

  @override
  String get seHalReaderTitle => 'SE HAL（底層直通）';

  @override
  String get seHalReaderSubtitle => '透過安全元件 HAL 直連 SIM 卡與內建 eSIM（需 Shizuku 授權）';

  @override
  String get seHalAdvancedSettings => 'SE HAL 進階設定';

  @override
  String seHalBorrowSlot(int slot) {
    return 'SIM$slot：借用通道 1';
  }

  @override
  String get seHalBorrowHint => '關閉時將新建邏輯通道；僅當通道 1 已選中 ISD-R 時才可開啟。';

  @override
  String get seHalBorrowTitle => '借用通道 1？';

  @override
  String seHalBorrowWarning(int slot) {
    return '僅當 SIM$slot 的通道 1 目前已處於 ISD-R 選中態時才可開啟；向其他應用傳送指令可能導致異常。操作完成後請及時關閉。';
  }

  @override
  String get seHalBorrowConfirm => '確認借用';

  @override
  String get seHalDownloadTitle => 'SE HAL：實驗性下載寫卡';

  @override
  String get seHalInstallWarning =>
      '此操作將寫入新設定檔並保留現有卡片。完成前請勿使用其他 LPA 或拔出 SIM 卡；若失敗請先重新整理列表核對後再重試啟用碼。';

  @override
  String get seHalPreviewWarning =>
      '預覽僅與伺服器及卡片握手核驗，不會實際寫入；正式安裝前會再次確認。期間請勿同時使用其他 LPA。';

  @override
  String get seHalAcceptInstall => '立即安裝';

  @override
  String get seHalContinuePreview => '繼續預覽';

  @override
  String get seHalDownloadUnusedQr => '下載（僅限未使用的 QR Code）';

  @override
  String get seHalReturnToEnable => '返回卡片列表啟用';

  @override
  String get seHalSwitchTitle => 'SE HAL：啟用設定檔';

  @override
  String get seHalDisableTitle => 'SE HAL：停用設定檔';

  @override
  String get seHalEnableWarning =>
      '目前已啟用的設定檔將被停用，行動網路會短暫重新連線。若狀態未更新，請先重新啟動手機核對後再試。';

  @override
  String get seHalDisableWarning => '停用後該設定檔的通話與數據將中斷。若狀態未更新，請先重新啟動手機核對後再試。';

  @override
  String get seHalAcceptSwitch => '啟用';

  @override
  String get seHalAcceptDisable => '停用';

  @override
  String get seHalStateChanged => '設定檔狀態已變更；若訊號未自動恢復，請重新啟動裝置。';

  @override
  String seHalStateUnknown(String error) {
    return 'SE HAL：$error\n目前執行結果未知，請先重新整理列表核對卡片狀態後再重試。';
  }

  @override
  String get seHalInstallNotVerified =>
      'SE HAL：無法確認寫入狀態，請先重新整理卡片列表核對後再決定是否重試啟用碼。';

  @override
  String seHalDeleteUnknown(String error) {
    return '無法確認刪除狀態：$error\n請重新整理卡片列表核對。';
  }

  @override
  String get pluginEsimCcRewards => 'eSIM.cc 積分獎勵';

  @override
  String get pluginEsimCcPortal => 'eSIM.cc 控制台';

  @override
  String get pluginEsimGgProfile => 'eSIM.gg 帳戶資料';

  @override
  String get pluginEsimGgPortal => 'eSIM.gg 控制台';

  @override
  String get pluginEsimGgWelcome => '歡迎造訪 eSIM.gg 控制台';

  @override
  String get pluginVisitWebsite => '造訪官網';

  @override
  String get omapiEuiccDetectedTitle => '保持此 eUICC 卡槽處於開啟狀態';

  @override
  String get omapiEuiccSystemDisableWarning =>
      '在 Android 系統設定中停用該 SIM/eSIM 卡槽可能導致 OMAPI 無法偵測到晶片；請直接在本應用內切換或停用卡片設定檔。若系統卡槽已關閉，請先在系統設定中重新開啟後再重新整理讀卡機列表。';

  @override
  String get deleteNotificationHistoryEntry => '刪除本機通知歷史紀錄';

  @override
  String get strictSmdpTlsTitle => '嚴格校驗 SM-DP+ TLS 憑證';

  @override
  String get strictSmdpTlsSubtitle =>
      '信任系統 CA 與內建 GSMA 正式根憑證以防啟用碼嗅探；遇到憑證鏈不規範的冷門卡時請關閉';

  @override
  String get strictSmdpTlsBadge => '嚴格 TLS';

  @override
  String get strictSmdpTlsHandshakeHint =>
      '目前已開啟「嚴格校驗 SM-DP+ TLS 憑證」，該電信商伺服器的 TLS 憑證鏈未通過系統 CA 或 GSMA 正式根憑證核驗。若確認電信商與目前網路環境可信，可關閉嚴格校驗後重試。';

  @override
  String get strictSmdpTlsDisableAndRetry => '關閉嚴格 TLS 校驗並返回重試';

  @override
  String get gatewayAllowLanHttpTitle => '允許區域網路明文直連 (LAN HTTP)';

  @override
  String get gatewayAllowLanHttpOnSubtitle =>
      '已開放區域網路私有 IP 監聽；離開家庭可信 Wi-Fi 時建議關閉';

  @override
  String get gatewayAllowLanHttpOffSubtitle =>
      '預設僅監聽本機迴路與 Tailscale 加密網，防止公共 Wi-Fi 嗅探';

  @override
  String gatewayLanBindUpdatedToast(String address) {
    return '閘道監聽範圍已切換：$address';
  }

  @override
  String get profileActiveBadge => '駐網中';

  @override
  String get profileTempActiveBadge => '臨時駐網';

  @override
  String get advancedSettings => '進階設定';

  @override
  String get advancedSettingsSubtitle => '資料庫備份、ISD-R AID、IMEI/TAC 與開發者診斷';

  @override
  String get displaySettingsSubtitle => '明暗外觀、卡片密度與數值顯示偏好';

  @override
  String get displayHeroDescription => '支援跟隨系統、淺色與深色外觀，室內暗光與戶外陽光下均清晰易讀。';

  @override
  String get clear => '清除';

  @override
  String get copy => '複製';

  @override
  String get reset => '重設';

  @override
  String get themeFollowSystem => '跟隨系統';

  @override
  String get themeCeramicLight => '陶瓷白鈦';

  @override
  String get themeObsidianDark => '黑曜暗鈦';

  @override
  String get navTabCards => '卡片矩陣';

  @override
  String get navTabLinkage => '3D 聯動';

  @override
  String get navTabLinkageHint => '基頻監控、代理聯動與虛擬定位';

  @override
  String get navTabComms => '通訊接碼';

  @override
  String get navTabCommsHint => 'Wi-Fi 通話、簡訊驗證碼與遠控閘道';

  @override
  String get navTabVault => '金庫診斷';

  @override
  String get navTabVaultHint => '保號帳本、LPA 囤卡庫與離線排障';

  @override
  String get linkageHubTitle => '3D 環境聯動中樞';

  @override
  String get linkageTabBaseband => '基頻態勢';

  @override
  String get linkageTabProxy => '代理聯動';

  @override
  String get linkageTabLocation => '虛擬定位';

  @override
  String get commsHubTitle => '通訊與接碼中樞';

  @override
  String get commsTabVoWifi => 'Wi-Fi 通話';

  @override
  String get commsTabSmsGateway => '簡訊接碼與遠控';

  @override
  String get vaultHubTitle => '金庫與系統診斷';

  @override
  String get vaultHubSubtitle => '保號帳本 · 囤卡保險箱 · 離線排障 · 系統診斷';

  @override
  String get vaultStatPendingCards => '待啟用囤卡';

  @override
  String get vaultStatDueSoon => '近期需保號';

  @override
  String get vaultStatBoundServices => '已綁重要服務';

  @override
  String get vaultChipFreeNvram => '目前晶片可用 NVRAM';

  @override
  String get vaultReaderQuickActions => '目前讀卡器快捷操作';

  @override
  String get vaultQuickPlainSim => '實體 SIM 診斷 & 晶片簡訊';

  @override
  String get vaultQuickSimPin => 'SIM PIN / PUK 管理';

  @override
  String get vaultCardLedgerTitle => '保號帳本與資費日曆';

  @override
  String get vaultCardLedgerSubtitle => '記錄海外卡餘額、單次保號成本與到期日曆';

  @override
  String get vaultBadgeBidirectionalSync => '雙向同步';

  @override
  String vaultBadgeDueCount(int count) {
    return '近期到期 $count 張';
  }

  @override
  String get vaultCardDormantTitle => '未啟用 LPA 卡片保險箱';

  @override
  String get vaultCardDormantSubtitle => '加密託管待寫啟用碼，對比晶片容量一鍵寫卡';

  @override
  String vaultBadgePendingCount(int count) {
    return '待啟用 $count 張';
  }

  @override
  String get vaultCardBindingTitle => '服務綁定與防誤刪台帳';

  @override
  String get vaultCardBindingSubtitle => '登記重要帳號綁卡關係，刪卡前自動攔截警示';

  @override
  String vaultBadgeBoundCount(int count) {
    return '已登記 $count 項';
  }

  @override
  String get vaultCardOfflineTitle => '離線電信商與容量工具箱';

  @override
  String get vaultCardOfflineSubtitle => '離線查詢主流電信商 PLMN、APN 與 ePDG 設定';

  @override
  String get vaultCardVoWifiTitle => '獨立 Wi-Fi 通話控制台';

  @override
  String get vaultCardVoWifiSubtitle => '透過讀卡器啟動 VoWiFi 簡訊、語音與 USSD';

  @override
  String get vaultCardDisplayTitle => '外觀模式與排版設定';

  @override
  String get vaultCardDisplaySubtitle => '切換淺色/深色外觀、卡片密度與顯示偏好';

  @override
  String get vaultCardDiagTitle => '硬體診斷與快取維護';

  @override
  String get vaultCardDiagSubtitle => '檢視讀卡器排查報告與清理本機執行日誌';

  @override
  String get stashToPendingVault => '暫存到未啟用卡片保險箱';

  @override
  String get sortKeepAlive => '保號優先';

  @override
  String get tempOtpSwitch5Min => '5 分鐘臨時切卡接碼';

  @override
  String get roamingDataGuardActivePill => '流量衛士';
}
