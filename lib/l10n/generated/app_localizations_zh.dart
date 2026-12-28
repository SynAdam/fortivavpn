// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class SZh extends S {
  SZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => '未连接';

  @override
  String get statusConnecting => '正在连接';

  @override
  String get statusConnected => '已连接';

  @override
  String get statusDisconnecting => '正在断开...';

  @override
  String get statusError => '错误';

  @override
  String get statusVerifying => '正在验证...';

  @override
  String get disconnect => '断开';

  @override
  String get connectBtn => '连接';

  @override
  String get disconnectBtn => '断开连接';

  @override
  String get pleaseWait => '请稍候';

  @override
  String get locationLabel => '位置';

  @override
  String get selectServer => '选择位置';

  @override
  String get serverLocation => '位置';

  @override
  String placeCityCountry(String city, String country) {
    return '$city，$country';
  }

  @override
  String get searchServers => '搜索服务器';

  @override
  String get locationsTitle => '位置';

  @override
  String get sortLatency => '排序：延迟';

  @override
  String get sortAZ => '排序：A-Z';

  @override
  String get sortedByLatency => '已按延迟排序';

  @override
  String get sortedAZ => '已按 A-Z 排序';

  @override
  String get pingAll => '全部测试';

  @override
  String get pinging => '正在测试...';

  @override
  String get ping => 'Ping';

  @override
  String get stop => '停止';

  @override
  String get fastestServer => '最快';

  @override
  String get timeout => '超时';

  @override
  String get tabCommunity => '社区';

  @override
  String get tabFree => '免费';

  @override
  String get tabPremium => '高级版';

  @override
  String get noCommunityServers => '暂无社区服务器';

  @override
  String get communityLoadFailed => '无法加载此列表';

  @override
  String get communityRetry => '重试';

  @override
  String get officialTabExplainer => '由 Fortiva 运营并保持在线。所有使用本应用的用户共享。从这里开始。';

  @override
  String get communityTabExplainer =>
      '由其他人共享的公共服务器。它们也许没有任何问题，但 Fortiva 并不运营这些服务器。速度和可用性可能有所不同。';

  @override
  String get noFreeServers => '暂无免费服务器';

  @override
  String get noPremiumServers => '暂无高级版服务器';

  @override
  String noResultsFor(String query) {
    return '没有找到「$query」的结果';
  }

  @override
  String get proBadge => '高级版';

  @override
  String get freeBadge => '免费';

  @override
  String get settings => '设置';

  @override
  String get connection => '网络';

  @override
  String get dnsConfiguration => 'DNS';

  @override
  String get customDns => '使用您自己的 DNS 服务器';

  @override
  String get blockAdultTitle => '屏蔽成人内容';

  @override
  String get blockAdultSubtitle =>
      'Fortiva 连接期间，已知的成人网站无法打开。更改此选项后，Fortiva 会重新连接。';

  @override
  String get directCountryTitle => '某个国家的网站不走 VPN';

  @override
  String get directCountrySubtitle =>
      '您所选国家的网站和地址将直接打开，不经过 Fortiva。加载更快，拒绝境外访客的网站也能使用，且不计入您的额度。您的网络服务商可以看到这些访问。其他所有流量仍经过 Fortiva。';

  @override
  String get directCountryOff => '关闭';

  @override
  String get directCountryOffDetail => '所有流量都经过 Fortiva';

  @override
  String get directCountryPickTitle => '选择国家';

  @override
  String get directCountrySearch => '搜索国家';

  @override
  String get directCountryDeviceRegion => '此设备的地区';

  @override
  String get directCountryNoMatch => '没有匹配的国家';

  @override
  String get about => '关于';

  @override
  String get privacyPolicy => '隐私政策';

  @override
  String get contactUs => '联系我们';

  @override
  String get rateOnGooglePlay => '在 Google Play 上为 Fortiva 评分';

  @override
  String get website => '网站';

  @override
  String get copyright => '© 2026 Fortiva';

  @override
  String get version => '版本';

  @override
  String get language => '语言';

  @override
  String get languageSubtitle => '界面语言';

  @override
  String get whatIsDns => '什么是 DNS？';

  @override
  String get dnsExplanation =>
      'DNS 会把网站名称转换成您的设备可以访问的地址。使用不同的 DNS 可以让网站加载更快，也有助于访问被您的运营商屏蔽的网站。';

  @override
  String get configuration => '设置';

  @override
  String get primaryDns => '主 DNS';

  @override
  String get primaryDnsHint => '默认：1.1.1.1';

  @override
  String get secondaryDns => '备用 DNS（可选）';

  @override
  String get secondaryDnsHint => '默认：8.8.8.8';

  @override
  String get saveConfiguration => '保存';

  @override
  String get dnsSaved => 'DNS 设置已保存';

  @override
  String get invalidPrimaryDns => '该主 DNS 地址无效';

  @override
  String get invalidSecondaryDns => '该备用 DNS 地址无效';

  @override
  String get statistics => '历史记录';

  @override
  String get overview => '概览';

  @override
  String get connectionsLabel => '会话次数';

  @override
  String get totalTime => '连接时长';

  @override
  String get dataUsage => '已用流量';

  @override
  String get uploaded => '已上传';

  @override
  String get downloaded => '已下载';

  @override
  String get total => '总计';

  @override
  String lastUpdated(String date) {
    return '最后更新：$date';
  }

  @override
  String today(String time) {
    return '今天 $time';
  }

  @override
  String get yesterday => '昨天';

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get noDataYet => '暂无会话数据';

  @override
  String get connectToStart => '连接后开始记录';

  @override
  String get errorConnectionFailed => '无法连接';

  @override
  String get errorServerNotWorking => '此位置无法使用。请试试其他位置。';

  @override
  String get errorServerNotForwarding => '此位置无法传输流量。请试试其他位置。';

  @override
  String get errorUnexpected => '意外错误';

  @override
  String get errorDisconnectionFailed => '无法断开连接';

  @override
  String get errorFailedToRegister => '设备注册失败';

  @override
  String get ipInformation => '查看我的 IP';

  @override
  String get connectionAnalytics => '历史记录';

  @override
  String get recentSessions => '最近的连接';

  @override
  String get speedTest => '速度测试';

  @override
  String get startTest => '运行诊断';

  @override
  String get download => '下载';

  @override
  String get upload => '上传';

  @override
  String get testingViaVpn => '正在通过隧道测试';

  @override
  String get testingDirect => '正在测试直接连接';

  @override
  String get splitTunneling => '路由配置';

  @override
  String get splitTunnelingDescription => '选择哪些应用类别绕过隧道。被排除的应用将使用您的直接网络连接。';

  @override
  String get enableSplitTunneling => '启用分流';

  @override
  String get splitTunnelActive => '所选应用绕过隧道';

  @override
  String get splitTunnelInactive => '所有流量都经过隧道';

  @override
  String get bypassVpnFor => '绕过隧道的应用';

  @override
  String get tools => '诊断';

  @override
  String get settingsGeneral => '通用';

  @override
  String get shareDiagnosticsTitle => '分享连接诊断信息';

  @override
  String get shareDiagnosticsBody =>
      '发送连接报告、您的运营商和国家/地区、手机型号和 Android 版本、Google Play 显示的您发现本应用的来源、您是否看过或点击过我们的消息、高级版优惠和邀请卡片、本应用何时通过 Google Play 请求评分、Google Play 是否在您的手机上销售高级版，以及您尝试购买高级版时发生了什么。开启期间，应用还会在后台测试服务器，其中包括他人共享的公共服务器。关闭后，这些测试会停止。我们绝不会看到您打开的页面或您发送的内容。';

  @override
  String get shareDiagnosticsBodyIos =>
      '发送连接报告、您的国家/地区、设备型号和系统版本，以及您是否看过或点击过我们的消息和邀请卡片。开启期间，应用还会在后台测试服务器。关闭后，这些测试会停止。我们绝不会看到您打开的页面或您发送的内容。';

  @override
  String get shareDiagnosticsBodyDesktop =>
      '发送连接报告、您的国家/地区，以及您是否看过或点击过我们的消息、高级版优惠和邀请卡片。开启期间，应用还会在后台测试服务器，其中包括他人共享的公共服务器。关闭后，这些测试会停止。我们绝不会看到您打开的页面或您发送的内容。';

  @override
  String get firstRunDataTitle => '您的隐私';

  @override
  String get firstRunDataIntro => '为提供服务，我们会收集：';

  @override
  String get firstRunDataDevice => '此设备的 ID 和应用版本';

  @override
  String get firstRunDataPlace => '您的语言和国家/地区';

  @override
  String get firstRunDataUsage => '您使用的流量，用于计算每日额度';

  @override
  String get firstRunDataTyped => '您发给客服的内容和您输入的代码';

  @override
  String get firstRunDataPurchases => '您在应用内购买高级版的记录';

  @override
  String get firstRunDataDiagnosticsOn => '默认开启。您可以随时在设置中关闭。';

  @override
  String get firstRunDataContinue => '继续';

  @override
  String firstRunDataTerms(String terms) {
    return '继续即表示您同意《$terms》';
  }

  @override
  String get firstRunDataTermsLink => '服务条款';

  @override
  String get security => '合规';

  @override
  String get privacyDashboard => '端点分析';

  @override
  String get privacyDashboardSubtitle => '您的 IP 地址及其位置';

  @override
  String get connectionAnalyticsSubtitle => '会话历史与报告';

  @override
  String get speedTestSubtitle => '吞吐量测量';

  @override
  String get splitTunnelingSubtitle => '配置路由策略';

  @override
  String get splashTagline => '无论您身在何处，都能私密访问';

  @override
  String get openSourceLicence => '开源许可证';

  @override
  String get sourceOfferTitle => '开源许可证';

  @override
  String get sourceOfferBody =>
      'Fortiva VPN 是基于 GNU General Public License v3 的自由软件。它构建于 Xray-core 和其他开源项目之上。\n\n您有权获得您所安装版本的完整源代码。如需索取，请发送邮件至 admin@fortivavpn.com 并注明您的应用版本。此承诺自您收到此版本之日起三年内有效。';

  @override
  String get close => '关闭';

  @override
  String get account => '账户';

  @override
  String get deleteAccount => '删除账户';

  @override
  String get deleteAccountSubtitle => '永久移除此设备和您的数据';

  @override
  String get deleteAccountConfirmTitle => '删除您的账户？';

  @override
  String get deleteAccountConfirmBody =>
      '这将移除您的设备注册、在我们服务器上为此设备创建的凭据以及您的客服聊天消息。此手机上的连接历史也会被清除。\n\n此操作无法撤销。您随时可以重新打开应用，从头开始。';

  @override
  String deleteAccountConfirmRetention(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
    );
    return '您的账户记录会立即删除。我们服务器日志中的副本会在 $_temp0 内清除。';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      '您的账户记录会立即删除。我们服务器日志中的副本会稍后按照我们隐私政策中的时间安排清除。';

  @override
  String get deleteAccountCancel => '保留我的账户';

  @override
  String get deleteAccountConfirm => '删除';

  @override
  String get deleteAccountInProgress => '正在删除您的账户';

  @override
  String get deleteAccountDone => '您的账户已删除。';

  @override
  String get deleteAccountFailed => '无法删除您的账户。请检查网络连接后重试。';

  @override
  String get homeTapToConnect => '点击连接';

  @override
  String get homeChecking => '正在检查连接';

  @override
  String get homePreparing => '正在准备您的访问权限';

  @override
  String get homeDisconnecting => '正在断开连接';

  @override
  String get homeFindingPath => '正在寻找路径';

  @override
  String get diagCheckingInternet => '正在检查您的网络';

  @override
  String get diagInternationalCut => '此网络的国际互联网已中断';

  @override
  String diagPathRow(String city, int n) {
    return '$city，路径 $n';
  }

  @override
  String get diagOpen => '畅通';

  @override
  String get diagBlocked => '已屏蔽';

  @override
  String get diagSkipped => '今天已跳过';

  @override
  String diagConnectingThrough(String city) {
    return '正在通过 $city 连接';
  }

  @override
  String get diagVerifying => '正在验证流量';

  @override
  String get diagNoInternet => '您的手机目前没有网络。';

  @override
  String get diagCutOff => '您的网络目前无法访问国际互联网。点击重试。';

  @override
  String get diagNothingOpen => '目前所有路径都被屏蔽。点击重试。';

  @override
  String get homeTryingAgain => '目前所有路径都被屏蔽。稍后将自动重试。';

  @override
  String get homeCutOffTryingAgain => '您的网络目前无法访问国际互联网。稍后将自动重试。';

  @override
  String get homeOfflineTryingAgain => '您的手机目前没有网络。稍后将自动重试。';

  @override
  String get diagPathFailed => '路径畅通，但隧道未能建立。点击重试。';

  @override
  String get openVpnSettings => '打开 VPN 设置';

  @override
  String get killSwitchTitle => '无 VPN 时屏蔽网络';

  @override
  String get killSwitchSubtitle => 'Fortiva 未连接时，Android 可以屏蔽这部手机上的所有网络连接。';

  @override
  String get killSwitchSteps =>
      '在 Android 的 VPN 设置中，点按 Fortiva VPN 旁边的齿轮图标。开启「始终开启的 VPN」，然后开启「屏蔽未使用 VPN 的所有连接」。';

  @override
  String get killSwitchUndo =>
      '开启后，在 Fortiva 连接之前，其他应用将无法上网。如需撤消，请在那里关闭「屏蔽未使用 VPN 的所有连接」。';

  @override
  String get yourServer => '您的服务器';

  @override
  String get yourServerCaption => '由 Fortiva 运营，凭据仅供本设备使用。';

  @override
  String get ourServer => '我们的服务器';

  @override
  String get ourServerCaption => '由 Fortiva 运营，所有人共享。在您的访问权限准备好之前使用。';

  @override
  String get communityServer => '社区服务器';

  @override
  String get communityServerCaption => '由他人共享的公共服务器。Fortiva 不运营此服务器。';

  @override
  String communityServerNumber(String n) {
    return '社区服务器 $n';
  }

  @override
  String get myServersTitle => '您的服务器';

  @override
  String get myServersExplainer =>
      '每台 Fortiva 设备在每个位置都会在我们的服务器上获得自己的凭据，这些凭据仅属于本次安装。无需账户。';

  @override
  String get myServersInUse => '使用中';

  @override
  String get myServersEmpty => '尚未分配服务器';

  @override
  String get myServersRetry => '重试';

  @override
  String get myServersPlaceUnavailable => '此位置目前不可用。请稍后再试。';

  @override
  String get myServersBlockedTitle => '您已用完今天的流量';

  @override
  String get myServersBlockedWait => '您的流量额度会自动重置。请稍后再来查看。';

  @override
  String myServersMoved(String place) {
    return '现在使用 $place';
  }

  @override
  String get copyLink => '复制链接';

  @override
  String get linkCopied => '链接已复制';

  @override
  String quotaUsedToday(String used, String limit) {
    return '今天已用 $used，共 $limit';
  }

  @override
  String get quotaUsedUp => '每日流量已用完';

  @override
  String get quotaUnlimited => '无限流量';

  @override
  String get quotaDaily => '每日流量';

  @override
  String get quotaLimitReached => '已达每日上限';

  @override
  String quotaLeftOf(String left, String limit) {
    return '剩余 $left，共 $limit';
  }

  @override
  String get quotaResetsShortly => '即将重置';

  @override
  String quotaResetsInHours(int hours) {
    return '$hours 小时后重置';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return '$minutes 分钟后重置';
  }

  @override
  String get myServersSubtitle => '此设备在我们服务器上的凭据';

  @override
  String get sharedServersTitle => '共享服务器';

  @override
  String get sharedServersSubtitle => '公共位置，作为备用';

  @override
  String get tabOfficial => '我们的服务器';

  @override
  String get noOfficialServers => '目前没有 Fortiva 服务器';

  @override
  String get inviteTitle => '邀请好友';

  @override
  String get inviteSubtitle => '赚取额外的每日流量';

  @override
  String get inviteYourCode => '您的邀请码';

  @override
  String get inviteShareAction => '分享邀请';

  @override
  String get inviteCopyAction => '复制邀请码';

  @override
  String get inviteCodeCopied => '邀请码已复制';

  @override
  String inviteShareMessage(String code, String url) {
    return '我在用的免费 VPN：Fortiva，很好用，无需注册。\n通过这个链接安装：\n$url\n我的邀请码：$code';
  }

  @override
  String get inviteHowItWorks => '运作方式';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
    );
    return '分享您的邀请码。当有人安装应用、输入邀请码并累计使用 VPN $_temp0 后，您的每日流量将增加 $amount。它会一直保留在您的账户中。';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
    );
    return '分享您的邀请码。当有人安装应用、输入邀请码并累计使用 VPN $_temp0 后，您每天都会获得更多流量。它会一直保留在您的账户中。';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return '分享您的邀请码。当有人安装应用、输入邀请码并使用 VPN 一段时间后，您的每日流量将增加 $amount。它会一直保留在您的账户中。';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      '分享您的邀请码。当有人安装应用、输入邀请码并使用 VPN 一段时间后，您每天都会获得更多流量。它会一直保留在您的账户中。';

  @override
  String inviteHowItWorksCap(String max) {
    return '通过邀请，您每天最多可获得 $max。';
  }

  @override
  String get inviteStatInvited => '已邀请';

  @override
  String get inviteStatEarning => '已达标';

  @override
  String get inviteStatBonus => '奖励流量';

  @override
  String inviteBonusPerDay(String amount) {
    return '每天 +$amount';
  }

  @override
  String get inviteNoBonusYet => '暂无奖励';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个邀请尚未达标',
      one: '1 个邀请尚未达标',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return '您通过邀请码 $code 加入';
  }

  @override
  String get inviteLoadFailed => '无法加载您的邀请码';

  @override
  String get inviteRetry => '重试';

  @override
  String get inviteHaveCodeTitle => '有邀请码吗？';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '请在安装后 $hours 小时内输入',
    );
    return '$_temp0';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours => '请在安装后尽快输入';

  @override
  String get inviteEnterCodeHint => '邀请码';

  @override
  String get inviteApplyAction => '使用';

  @override
  String get inviteNotNowAction => '暂不';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 个不同的日子',
    );
    return '邀请已接受。从今天起，当您在 $_temp0使用 VPN 后，邀请就会计入。';
  }

  @override
  String get inviteClaimAcceptedNoDays => '邀请已接受。从今天起，当您使用 VPN 一段时间后，邀请就会计入。';

  @override
  String get inviteClaimAlready => '此设备已使用过邀请码';

  @override
  String get inviteClaimRejected => '该邀请码无效。请检查后重试';

  @override
  String get inviteClaimNetwork => '无法连接到服务器。请重试';

  @override
  String get inviteCardTitle => 'Fortiva 用着还好吗？发给朋友吧';

  @override
  String get inviteCardBody => '把安装链接发给朋友，让他们也能免费连接。';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '朋友开始使用 Fortiva 后，您将获得 $days 天高级版。',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount => '朋友开始使用 Fortiva 后，您将获赠高级版。';

  @override
  String get inviteSendTelegram => 'Telegram';

  @override
  String get inviteSendWhatsApp => 'WhatsApp';

  @override
  String get inviteCopyLink => '复制链接';

  @override
  String get inviteOtherApps => '其他应用';

  @override
  String get inviteLinkCopied => '邀请消息已复制';

  @override
  String get invitePasteBody => '从好友发来的消息中复制邀请码，然后粘贴到这里。';

  @override
  String get invitePasteAction => '粘贴';

  @override
  String get inviteErrorTooLate => '这部手机已超过输入邀请码的期限。';

  @override
  String get inviteErrorUnknown => '找不到这个邀请码。请从好友的消息中重新复制。';

  @override
  String get inviteErrorOwnCode => '这是您自己的邀请码。请输入好友的邀请码。';

  @override
  String get inviteErrorMutual => '您和好友不能互相邀请。';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '每位开始使用 Fortiva 的好友还会为您带来 $days 天高级版。',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: '通过邀请，您最多可获得 $max 天高级版。',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive => '只要您的好友继续使用 Fortiva，您的奖励就会持续。如果有好友停止使用，奖励可能会下降。';

  @override
  String inviteTreeNext(String amount) {
    return '您的下一名好友达标并保持活跃后，每天增加 $amount。';
  }

  @override
  String inviteTreeKept(String amount) {
    return '您的奖励每天不会低于 $amount，这是您之前邀请带来的奖励。只有在您的某个邀请被移除时，这个数额才可能下降。';
  }

  @override
  String get inviteTreeSlotsTitle => '您的位置';

  @override
  String get inviteTreeSlotActive => '活跃';

  @override
  String get inviteTreeSlotNotActive => '当前不活跃';

  @override
  String get inviteTreeSlotEmpty => '空位';

  @override
  String inviteTreePaysNow(String amount) {
    return '当前每天 +$amount';
  }

  @override
  String inviteTreePairFull(String amount) {
    return '双方都活跃时每天 +$amount';
  }

  @override
  String get inviteTreeNothingYet => '暂无';

  @override
  String get inviteTreeFriendsTitle => '通过您的位置';

  @override
  String get inviteTreeRowFriends => '在您的位置中';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: '相隔 $steps 步',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people 人',
    );
    return '$_temp0，$active 人活跃';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other: '分享您的邀请码。最先达标的 $slots 位好友会成对填满您的位置。',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber => '分享您的邀请码。最先达标的好友会成对填满您的位置。';

  @override
  String get inviteTreeHowPair => '一对中双方都活跃时，奖励更多。';

  @override
  String get inviteTreeHowFriendsSlots =>
      '您的位置满了以后，您之后达标的好友会进入下一个空位，离您更远。他们也会为您增加流量，离您越远，增加得越少。';

  @override
  String get inviteTreeHowOthers => '您的第一对位置也可能由您没有邀请的人填入。他们同样会为您增加流量。';

  @override
  String inviteTreeHowActive(int days, int window) {
    return '好友在最近 $window 天内至少使用 VPN $days 天，就算作活跃。';
  }

  @override
  String get inviteTreeHowActiveNoNumber => '好友只要持续使用 VPN，就算作活跃。';

  @override
  String inviteTreeHowCap(String max) {
    return '邀请每天最多可增加 $max。';
  }

  @override
  String get inviteTreeHowCapNoAmount => '邀请可增加的流量有每日上限。';

  @override
  String get inviteTreeIntroTitle => '好友如何增加流量';

  @override
  String get inviteTreeIntroOpen => '逐步了解';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return '第$current步，共$total步';
  }

  @override
  String get inviteTreeIntroSkip => '跳过';

  @override
  String get inviteTreeIntroNext => '下一步';

  @override
  String get inviteTreeIntroBack => '上一步';

  @override
  String get inviteTreeIntroDone => '完成';

  @override
  String get inviteTreeIntroYou => '您';

  @override
  String get inviteTreeIntroSlotsTitle => '好友成对填满您的位置';

  @override
  String get inviteTreeIntroSlotsArt =>
      '您、您的邀请码，以及成对排列的您的位置。每个位置显示它是空的，或者里面的人是活跃还是当前不活跃。';

  @override
  String get inviteTreeIntroPairTitle => '一对中双方都活跃时，增加最多';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return '当您第一对中的双方都活跃时，每天增加 $full。只有一方活跃时，每天增加 $one。';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return '当您第一对中的双方都活跃时，每天增加 $full。只有一方活跃时，不增加流量。';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return '当您第一对中的双方都活跃时，每天增加 $full。只有一方活跃时，增加得更少。';
  }

  @override
  String get inviteTreeIntroPairOthersLess => '您的其他对增加得更少。';

  @override
  String inviteTreeIntroAdds(String amount) {
    return '每天 +$amount';
  }

  @override
  String get inviteTreeIntroYourFriend => '您的好友';

  @override
  String get inviteTreeIntroTotalTitle => '来自好友的流量';

  @override
  String get inviteTreeIntroTotalNow => '当前来自好友';

  @override
  String get inviteTreeIntroTotalMost => '邀请最多可增加';

  @override
  String get inviteTreeIntroTotalKept => '从之前邀请保留的部分';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return '免费流量加上好友带来的流量，每天最多可达 $max。';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return '每天 $amount';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return '您的下一名好友达标并保持活跃后，每天增加 $amount。这不会加到今天的流量中。';
  }

  @override
  String get inviteTreeHero => '好友让您每天的流量更多';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '每位用您的邀请码达标的好友，还会为您增加 $days 天 Premium。',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: '邀请最多可为您增加 $max 天 Premium。',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          '用您的邀请码加入的好友可以为您每天的流量增加额度。您有 $slots 个位置留给他们。每个位置放一名好友，位置两两成对。您的第一对位置最先填满。您的位置填满后，仍然可以有更多好友加入。',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      '用您的邀请码加入的好友可以为您每天的流量增加额度。您有一些位置留给他们。每个位置放一名好友，位置两两成对。您的第一对位置最先填满。您的位置填满后，仍然可以有更多好友加入。';

  @override
  String get inviteTreeIntroJoinTitle => '好友如何占到位置';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '您的好友必须在安装 Fortiva 后 $hours 小时内，在自己的邀请页面输入您的邀请码。',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      '您的好友必须在安装 Fortiva 后不久，在自己的邀请页面输入您的邀请码。';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '之后，他们需要在 $days 个不同的日子使用 VPN。然后他们就达标了，并占用下一个空位。',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      '之后，他们需要使用 VPN 一段时间。然后他们就达标了，并占用下一个空位。';

  @override
  String get inviteTreeIntroJoinPlay =>
      '如果他们通过您的链接从 Google Play 安装，邀请码会自动替他们填好。';

  @override
  String get inviteTreeIntroJoinWaiting =>
      '在达标之前，您的邀请页面会把他们计入「已邀请」，但还不会计入「已达标」。';

  @override
  String get inviteTreeIntroJoinStepCode => '输入您的邀请码';

  @override
  String get inviteTreeIntroJoinStepUse => '使用 VPN';

  @override
  String get inviteTreeIntroJoinStepSlot => '占用位置';

  @override
  String get inviteTreeIntroJoinArt => '好友输入您的邀请码，在不同的日子使用 VPN，然后占用下一个空位。';

  @override
  String get inviteTreeIntroPairsBody => '每一对都可以为您增加流量。一对中双方都活跃时，增加得最多。';

  @override
  String get inviteTreeIntroPairsCaption => '每一对每天为您的流量增加多少';

  @override
  String get inviteTreeIntroBothActive => '双方活跃';

  @override
  String get inviteTreeIntroOneActive => '一方活跃';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => '无';

  @override
  String get inviteTreeIntroPairNow => '突出显示的数额就是您的各对现在增加的流量。';

  @override
  String get inviteTreeIntroPairsArt => '您的各对位置，以及每一对在双方都活跃时和只有一方活跃时每天增加多少。';

  @override
  String get inviteTreeIntroActiveTitle => '好友在活跃期间为您增加流量';

  @override
  String get inviteTreeIntroActiveStops =>
      '如果好友停止使用 Fortiva，他们所在的一对增加得更少，您的奖励也可能下降。他们会保留自己的位置。当他们再次使用 Fortiva 时，这一对又会增加得更多。';

  @override
  String get inviteTreeIntroActiveFar => '离您更远、为您增加流量的人，也只有在活跃期间才会计入。';

  @override
  String get inviteTreeIntroActiveArt => '其中有好友已停止使用 Fortiva 的一对。现在这一对增加得更少。';

  @override
  String get inviteTreeIntroFullTitle => '当您的位置都满了';

  @override
  String get inviteTreeIntroFullBody =>
      '当您的位置全部被占用后，您的下一名好友会进入您位置上某个人的第一对位置，按顺序从您的第一个位置开始。这一对为那个人增加流量，为您增加得更少。';

  @override
  String get inviteTreeIntroFullLess => '位置离您越远，为您增加得越少。非常远的位置不会增加任何流量。';

  @override
  String get inviteTreeIntroNextFriend => '您的下一名好友';

  @override
  String get inviteTreeIntroLaterFriend => '以后的好友';

  @override
  String get inviteTreeIntroFullArt =>
      '以后的好友占用您位置上某个人的第一对位置中的空位。这一对为那个人增加流量，为您增加得更少。';

  @override
  String get inviteTreeIntroOthersTitle => '您的第一对位置可能有您没有邀请的人';

  @override
  String get inviteTreeIntroOthersWhy =>
      '您是用好友的邀请码加入的。当这位好友的位置满了，他之后的好友可以占用您第一对位置中的空位。其他人的好友也可以。无论是谁占用，都会像您自己的好友一样为您增加流量。';

  @override
  String get inviteTreeIntroOthersYours => '您自己的好友会填满您其余的空位，之后再进入更远的空位。';

  @override
  String get inviteTreeIntroNotInvited => '不是您邀请的';

  @override
  String get inviteTreeIntroOthersArt =>
      '您的第一对位置示例：其中有您邀请的好友，也有您没有邀请的人。两者在活跃期间都会为您增加流量。';

  @override
  String get inviteTreeIntroShareTitle => '邀请会使用 Fortiva 的好友';

  @override
  String get inviteTreeIntroShareBody => '好友只有在活跃期间才会为您增加流量。把邀请发给需要 VPN 的好友吧。';

  @override
  String get inviteTreeQaTitle => '常见问题';

  @override
  String get inviteTreeQaCountQ => '我的好友输入了我的邀请码。他们什么时候占到位置？';

  @override
  String get inviteTreeQaCountDay =>
      '只有当天通过 VPN 使用了一些流量，那天才算数。只打开应用是不够的。这些日子没有截止期限。';

  @override
  String get inviteTreeQaCountOther =>
      '已经输入过邀请码的手机不能再输入其他邀请码。您和好友也不能互相输入对方的邀请码。';

  @override
  String get inviteTreeQaDownQ => '为什么我的奖励下降了？';

  @override
  String get inviteTreeQaDownA =>
      '某个为您增加流量的人现在不活跃。可能是您位置上的好友，也可能是更远的人。当他们再次使用 Fortiva 时，又会为您增加流量。';

  @override
  String get inviteTreeQaDownLater =>
      '停止使用的好友在之后一段时间内仍算作活跃。所以您的奖励可能在他们停止一段时间后才下降。';

  @override
  String get inviteTreeQaDownRemoved =>
      '当邀请被移除时，您的奖励也可能下降，例如这位好友删除了自己的 Fortiva 账户。';

  @override
  String get inviteTreeQaFullQ => '我的位置满了以后会怎样？';

  @override
  String get inviteTreeQaFullFurther =>
      '当这些第一对位置也满了，您的下一名好友会去得更远，进入这些对中某个人的第一对位置。这一对为那个人增加流量，并为您和你们之间的每个人增加较少的流量。';

  @override
  String get inviteTreeQaFriendsQ => '好友的好友会为我增加流量吗？';

  @override
  String get inviteTreeQaFriendsA =>
      '其中一部分会。您位置上每个人的第一对位置为那个人增加流量，也为您增加较少的流量。他们的其他各对只为他们自己增加流量。更远的地方，只有第一对位置会为您增加流量，而且越远增加得越少，直到不再增加。';

  @override
  String get inviteTreeQaOthersQ => '我位置上那些不是我邀请的人是谁？';

  @override
  String get inviteTreeQaOthersA =>
      '他们是某个位置已满的人的好友，例如邀请您的人的好友。他们占用了您第一对位置中的空位，您不能选择或移除他们。他们会像您自己的好友一样为您增加流量。';

  @override
  String get inviteTreeQaSumQ => '为什么我的奖励和邀请页面上的数额不一样？';

  @override
  String get inviteTreeQaSumA =>
      '「通过您的位置」中的每一行，显示该行的人现在增加的流量。您的奖励是这些流量的总和，但不超过上限。';

  @override
  String get inviteTreeQaSlotQ => '我能空出一个位置，或者选择由谁来占用吗？';

  @override
  String get inviteTreeQaSlotA =>
      '不能。好友即使停止使用 Fortiva，也会保留自己的位置。只有在他们的邀请被移除时，例如他们删除了自己的 Fortiva 账户，这个位置才会重新空出来。空位按顺序填满，任何人都不能选择由谁来占用。';

  @override
  String get inviteTreeQaPrivacyQ => '我的好友能看到我是否在使用 Fortiva 吗？';

  @override
  String get inviteTreeQaPrivacyA =>
      '如果您是用好友的邀请码加入的，您所在位置的主人可以看到您是活跃还是当前不活跃。其他人只能看到有多少人活跃，看不到是谁。邀请页面从不显示任何人的名字、手机或使用量。';

  @override
  String get inviteTreeQaLimitQ => '有上限吗？';

  @override
  String get inviteTreeQaLimitMore => '当您的邀请增加到这个数额后，更多好友也不会再增加流量。';

  @override
  String get inviteTreeQaKeptQ => '我已有的奖励会怎样？';

  @override
  String get inviteTreeQaKeptMore =>
      '当您之前邀请带来的奖励多于好友现在增加的流量时，您会获得之前的奖励。两者不会相加。';

  @override
  String get inviteTreeQaKeptRemoved =>
      '当这位好友删除自己的 Fortiva 账户，或 Fortiva 因滥用取消该邀请时，邀请会被移除。';

  @override
  String get inviteTreeQaChangedQ => '邀请有哪些变化？';

  @override
  String get inviteTreeQaChangedA =>
      '以前，每位达标的好友会增加固定数额的流量。现在，好友在活跃期间通过您的位置和各对增加流量，您的奖励也可能下降。';

  @override
  String get inviteTreeQaPremiumQ => '邀请会增加 Premium 天数吗？';

  @override
  String get inviteTreeQaPremiumOwn => '您的好友占用哪个位置都没关系。不是您邀请的人不会增加 Premium 天数。';

  @override
  String get inviteTreeQaGetsQ => '我的好友能得到什么吗？';

  @override
  String get inviteTreeQaGetsA =>
      '输入您的邀请码本身不会。和所有人一样，他们有自己的邀请码和位置，用他们的邀请码加入的好友会为他们增加流量。达标后，他们的第一对位置也可能有他们没有邀请的人，这些人也会为他们增加流量。';

  @override
  String get inviteTreeQaGetsSee =>
      '如果他们在您的位置上，您可以看到他们是活跃还是当前不活跃。您永远看不到他们的名字或使用量。';

  @override
  String get inviteTreeKeptFloor =>
      '您现在的奖励等于之前邀请保留下来的数额。当好友加起来增加的流量超过这个数额时，奖励就会上升。';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return '好友每天最多可为您增加 $most。您的免费流量加上好友带来的流量，每天最多可达 $total。';
  }

  @override
  String get inviteTreeIntroPairsOrder => '您的第一对增加得最多。之后的每一对增加得更少。';

  @override
  String get inviteTreeIntroInvitedYou => '邀请您的人';

  @override
  String get inviteTreeIntroGuide => '逐步说明';

  @override
  String get inviteTreeQaCostQ => '好友会因为我而失去流量吗？';

  @override
  String get inviteTreeQaCostA => '不会。好友为您增加的流量，不会从他们自己的流量里扣除。他们每天的流量不会因为您而改变。';

  @override
  String get inviteTreeQaStartQ => '好友带来的流量从什么时候开始？';

  @override
  String get inviteTreeQaStartA =>
      '从好友占到一个位置并且活跃时开始。您的奖励会随时更新，所以不久后、当天就会上升。好友达标之前，不会增加任何流量。';

  @override
  String get inviteTreeQaPhoneQ => '如果好友重新安装 Fortiva 或换了手机，会怎样？';

  @override
  String get inviteTreeQaPhoneA =>
      '如果在原来的手机上重新安装，Fortiva 通常能再次认出这部手机，什么都不会改变。新手机对 Fortiva 来说是新设备。位置仍然属于旧手机，旧手机不再使用后，就会被算作不活跃。';

  @override
  String get premiumSourceInvite => '来自您的邀请';

  @override
  String quotaBonusIncluded(String amount) {
    return '包含 $amount 邀请奖励';
  }

  @override
  String get updateTitle => '有可用更新';

  @override
  String get updateRequiredTitle => '需要更新';

  @override
  String updateBody(String version) {
    return 'Fortiva $version 已发布。请更新以获取最新修复。';
  }

  @override
  String get updateRequiredBody => '此版本已不再受支持。请更新以继续使用 Fortiva。';

  @override
  String updateTvDownloader(String address) {
    return '在这台电视上打开 Downloader 应用，输入 $address 即可安装最新版本。';
  }

  @override
  String get updateNow => '更新';

  @override
  String get updateLater => '稍后';

  @override
  String get updateDownloading => '正在下载更新...';

  @override
  String get updateInstalling => '正在安装更新。Fortiva 稍后会重新打开。';

  @override
  String get updateFromPlay => 'Google Play';

  @override
  String get updateFromTelegram => 'Telegram 频道';

  @override
  String get updateConnect => '连接';

  @override
  String get updateConnectHint => '如果 Google Play 或 Telegram 打不开，请先点击「连接」。';

  @override
  String get updateConnected => '您已连接。现在就下载更新吧。';

  @override
  String get updateReconnect => '无法使用？重新连接';

  @override
  String get updateDisconnect => '断开连接';

  @override
  String get updateDisconnectHint => '点击「断开连接」，通过您的普通网络下载更新。';

  @override
  String get updateNotCarrying => '您已连接，但没有任何数据通过。请尝试重新连接，或点击「断开连接」使用您的普通网络。';

  @override
  String get diagVerdictNoInternet => '您的手机没有网络连接。在网络恢复之前，Fortiva 无法连接。';

  @override
  String get diagVerdictCutOff => '您的网络目前无法访问国际互联网。请几分钟后再试。';

  @override
  String get diagVerdictNeedsPermission =>
      'Fortiva 没有运行 VPN 的权限，或者其他 VPN 应用被设为始终开启。';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'Fortiva 没有运行 VPN 的权限。请重试，并在系统询问时允许。';

  @override
  String get diagVerdictServerUnreachable => '无法从您的网络访问此服务器。它要么在此处被屏蔽，要么已停机。';

  @override
  String get diagVerdictBlockedTls => '与此服务器的连接在建立过程中被切断。这正是网络过滤的表现。';

  @override
  String get diagVerdictThrottled => '服务器通过了所有检查，但隧道仍然没有传输任何数据。连接正在被限速。';

  @override
  String get diagVerdictNoWayThrough =>
      '目前在此网络上找不到可以通过的线路。请稍后再试，或换用其他网络连接，例如移动数据或 Wi-Fi。';

  @override
  String get diagVerdictNoInterface =>
      '此设备没有让 Fortiva 建立 VPN 连接。请重启设备，然后再试一次。如果仍然不行，此设备可能不允许 VPN 应用。';

  @override
  String get diagCheckInternet => '检查您的网络';

  @override
  String diagTryServer(String server) {
    return '用 $server 重新搜索';
  }

  @override
  String get diagTryAnotherServer => '试试其他服务器';

  @override
  String get diagDetails => '详情';

  @override
  String get diagDetailsHide => '隐藏详情';

  @override
  String privateDnsWarning(String host) {
    return '私人 DNS 已开启（$host），因此部分网站可能无法打开。请在手机设置中关闭私人 DNS。';
  }

  @override
  String get openNetworkSettings => '打开网络设置';

  @override
  String testPointStatus(String time, int open, int total) {
    return '测试点 · 最后检查 $time · $total 个通道中有 $open 个畅通';
  }

  @override
  String get messagesTooltip => '消息';

  @override
  String get inboxTitle => '消息';

  @override
  String get inboxEmpty => '目前没有消息。';

  @override
  String get messageClose => '关闭';

  @override
  String get supportTitle => '客服';

  @override
  String get supportTooltip => '与客服聊天';

  @override
  String get supportAskAction => '咨询客服';

  @override
  String get supportContactSubtitle => '在应用内与我们聊天';

  @override
  String get supportAutomaticNotice => '回答由系统自动生成，可能有误。';

  @override
  String get supportStaffNotice => '自动回答暂时关闭。您的消息将发送给我们的团队。';

  @override
  String get supportAiNoticeTitle => '这里由 AI 回答';

  @override
  String get supportAiNoticeBody =>
      '回复由代表我们工作的 AI 服务撰写。它会收到您的问题、本聊天的内容，以及有关您的设备和连接的信息。';

  @override
  String get supportAiNoticeTeam => '点击「以后再说」，您的消息将只发送给我们的团队。';

  @override
  String get supportAiNoticeNotNow => '以后再说';

  @override
  String get supportAiNoticeAgree => '同意';

  @override
  String get supportAiTeamOnlyLine => '只有我们的团队会阅读您的消息。点击此处向 AI 提问。';

  @override
  String get supportAiAgreedLine => 'AI 会回答您的消息。点击此处改为只发送给我们的团队。';

  @override
  String get supportAiToTeamLine => '点击此处，将您的消息只发送给我们的团队。';

  @override
  String get supportInputHint => '请输入您的问题';

  @override
  String get supportInputHintTeam => '给我们的团队留言';

  @override
  String get supportSend => '发送';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return '今天剩余提问次数：$remaining/$limit';
  }

  @override
  String supportWaitIn(String time) {
    return '您可以在 $time 后再次提问。';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours 小时 $minutes 分钟';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes 分钟';
  }

  @override
  String get supportNewConversation => '新对话';

  @override
  String get supportSending => '正在发送';

  @override
  String get supportNotSent => '未发送。点击重试。';

  @override
  String get supportRateUp => '有帮助';

  @override
  String get supportRateDown => '没有帮助';

  @override
  String get supportRatedDown => '谢谢。我们的团队会查看这条回答。';

  @override
  String get supportCopied => '已复制';

  @override
  String get supportTeamLabel => 'Fortiva 团队';

  @override
  String get supportUnavailable => '聊天功能目前不可用。';

  @override
  String get supportOpenTelegram => '在 Telegram 上给我们留言';

  @override
  String get supportGenericError => '出了点问题。请重试。';

  @override
  String supportCodeTooLong(int max) {
    return '您的消息太长了。请控制在 $max 个字符以内。';
  }

  @override
  String get supportCodeEmpty => '您的消息是空的。';

  @override
  String get supportCodeWaitReply => '请等待上一个问题的回答。';

  @override
  String get supportCodeSlowDown => '您发送消息太快了。请稍等片刻。';

  @override
  String get supportCodeQuotaDay => '您已用完今天的提问次数。';

  @override
  String get supportCodePaused => '自动回答已暂停。';

  @override
  String get supportCodeBusy => '我们的助手目前很忙。请过几分钟再试。';

  @override
  String get supportCodeGreeting => '您好！关于 Fortiva，有什么可以帮您？';

  @override
  String get supportCodeGibberish => '抱歉，我没有理解。请重新写一下您的问题。';

  @override
  String get supportCodeRedacted => '我们已从您的消息中移除了个人信息和链接。';

  @override
  String get supportCodeRedactedEmpty => '您的消息只包含个人信息或链接，因此未发送。请用文字描述问题。';

  @override
  String get supportCodeOffTopic => '我只能解答关于使用 Fortiva 的问题。';

  @override
  String get supportCodeAbuse => '请保持礼貌。我是来帮您解决 Fortiva 相关问题的。';

  @override
  String get supportCodeAiUnavailable => '助手这次无法回答。请稍后再试。';

  @override
  String get supportCodeToStaff => '已发送给我们的团队。他们的回复会显示在这里。';

  @override
  String get supportCodeTicketOpened => '我们已将您的问题转交给团队。他们的回复会显示在这里。';

  @override
  String get supportCodeNotSent => '此消息无法发送。如果您仍需帮助，请重新输入。';

  @override
  String get supportAssistantSubtitle => 'AI 助手';

  @override
  String get supportThinkingReading => '正在阅读您的问题';

  @override
  String get supportThinkingSearching => '正在寻找答案';

  @override
  String get supportThinkingWriting => '正在撰写回答';

  @override
  String get supportThinkingStill => '仍在处理中，感谢您的耐心等待';

  @override
  String get supportSuggestConnect => '我无法连接';

  @override
  String get supportSuggestData => '我今天还有多少流量？';

  @override
  String get supportSuggestSlow => '我的连接很慢';

  @override
  String get supportSuggestBusy => '现在是高峰期吗？';

  @override
  String get supportSuggestPremium => '怎样获得高级版？';

  @override
  String get supportWithTeam => '此对话现在由我们的团队处理。';

  @override
  String get supportTryAgainSoon => '请过几分钟再试。';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours 小时';
  }

  @override
  String get supportUnreadReply => '新回复';

  @override
  String get premiumTitle => '高级版';

  @override
  String get premiumTileSubtitle => '无限流量，没有每日上限';

  @override
  String get premiumTileActive => '高级版已开启';

  @override
  String get premiumGetUnlimited => '获取无限流量';

  @override
  String get premiumHeadline => '获取无限流量';

  @override
  String get premiumPitch => '高级版取消每日上限，在到期之前您可以随意使用流量。';

  @override
  String get premiumActiveTitle => '高级版已开启';

  @override
  String premiumActiveUntil(String date) {
    return '无限流量至 $date';
  }

  @override
  String get premiumActiveNoDate => '无限流量';

  @override
  String get premiumRenews => '通过 Google Play 自动续订';

  @override
  String get premiumPlayOtherDevices =>
      '通过 Google Play，您的其他设备也可使用，只需在那台设备上打开 Fortiva。';

  @override
  String get premiumSourceKey => '已通过密钥激活';

  @override
  String get premiumSourceGooglePlay => '已通过 Google Play 支付';

  @override
  String get premiumSourceManual => '来自 Fortiva 团队的礼物';

  @override
  String get premiumSourceEvent => '活动礼物';

  @override
  String get premiumYourKey => '您的密钥';

  @override
  String get premiumKeyHint => '请妥善保管此密钥。在其他手机上输入它，即可将高级版转移过去。';

  @override
  String premiumKeyHintDevices(int count) {
    return '请妥善保管此密钥。它可同时在 $count 台设备上使用，请在每台设备上分别输入。';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '最多可转移到其他手机 $count 次',
      one: '只能转移到其他手机 1 次',
    );
    return '密钥在 $_temp0 内$_temp1。';
  }

  @override
  String get premiumKeyMovesNoNumber => '密钥转移到其他手机的次数有限。';

  @override
  String get premiumCopy => '复制';

  @override
  String get premiumCopied => '已复制';

  @override
  String get premiumChoosePlan => '选择套餐';

  @override
  String premiumPlanDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天无限流量',
    );
    return '$_temp0';
  }

  @override
  String get premiumPlanNoDays => '无限流量';

  @override
  String get premiumBuy => '购买';

  @override
  String get premiumPlayUnavailable => 'Google Play 目前不可用。请稍后再试。';

  @override
  String get premiumPlayPending => '您的付款正在 Google Play 中等待处理。付款完成后高级版将立即开启。';

  @override
  String get premiumPlayConfirming => '正在确认您的购买...';

  @override
  String get premiumPlayRetrying => '您的付款已完成，但我们尚未能确认。我们会继续尝试，您无需再次付款。';

  @override
  String get premiumPlayRefused => '我们无法确认此次购买。如果您已被扣款，请联系客服。';

  @override
  String get premiumPlayNotAvailable => '高级版目前在此手机上不可用。如果您已被扣款，请联系客服。';

  @override
  String get premiumNotAvailable => '高级版目前在此手机上不可用。';

  @override
  String get premiumPlayFailed => '购买未完成。请重试。';

  @override
  String get premiumNowOn => '高级版已开启。尽情享用无限流量吧。';

  @override
  String get premiumRestore => '恢复购买';

  @override
  String get premiumRestoreDone => '您的购买已在此手机上恢复。';

  @override
  String get premiumRestoreNone => 'Google Play 中没有可恢复的购买。';

  @override
  String get premiumRestoreFailed => '无法恢复您的购买。请稍后再试。';

  @override
  String get premiumRestoreDevicesFull =>
      '此购买已在可用的最多设备上使用。请在「客服」中联系我们，我们会为您处理。';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 天扣费。自动续订，直到您取消。',
      one: '每天扣费。自动续订，直到您取消。',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 周扣费。自动续订，直到您取消。',
      one: '每周扣费。自动续订，直到您取消。',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 个月扣费。自动续订，直到您取消。',
      one: '每月扣费。自动续订，直到您取消。',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 年扣费。自动续订，直到您取消。',
      one: '每年扣费。自动续订，直到您取消。',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod => '自动续订，直到您取消。';

  @override
  String get premiumOfferFree => '免费';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 天',
      one: '首日',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 周',
      one: '首周',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 个月',
      one: '首月',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 年',
      one: '首年',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return '之后 $price。';
  }

  @override
  String premiumOfferSave(int percent) {
    return '节省 $percent%';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '个月',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '天',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '节省 $percent%';
  }

  @override
  String premiumOfferEnds(String date) {
    return '优惠截至 $date';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '高级版的价格为每 $count 天 $price。',
      one: '高级版的价格为每天 $price。',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '高级版的价格为每 $count 周 $price。',
      one: '高级版的价格为每周 $price。',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '高级版的价格为每 $count 个月 $price。',
      one: '高级版的价格为每月 $price。',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '高级版的价格为每 $count 年 $price。',
      one: '高级版的价格为每年 $price。',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '仅限前 $count 天',
      one: '仅限首日',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '仅限前 $count 周',
      one: '仅限首周',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '仅限前 $count 个月',
      one: '仅限首月',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '仅限前 $count 年',
      one: '仅限首年',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return '每月 $price';
  }

  @override
  String get premiumLowestPerMonth => '每月最低价';

  @override
  String premiumLessThanMonthly(int percent) {
    return '比按月付费省 $percent%';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 天',
      one: '首日',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 周',
      one: '首周',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 个月',
      one: '首月',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '前 $count 年',
      one: '首年',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '之后每 $count 个月',
      one: '之后每月',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '之后每 $count 年',
      one: '之后每年',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => '直到您取消';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '以 $price 购买 $count 个月',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return '以 $price 购买';
  }

  @override
  String get premiumBuyFreeTrial => '开始免费试用';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '之后每 $count 个月 $price。自动续订。',
      one: '之后每月 $price。自动续订。',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '之后每 $count 年 $price。自动续订。',
      one: '之后每年 $price。自动续订。',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 个月续订。',
      one: '每月续订。',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '每 $count 年续订。',
      one: '每年续订。',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime => '可随时在 Google Play 中取消。';

  @override
  String get premiumLoadingPrices => '正在加载价格';

  @override
  String get premiumPlayCancelNote =>
      '您可以随时在 Google Play 中取消。高级版会持续到您已付费的期限结束。';

  @override
  String get premiumManageSubscription => '管理或取消订阅';

  @override
  String get premiumCurrentPlan => '当前套餐';

  @override
  String get premiumPlaySubscribed =>
      '您已有 Google Play 订阅。请在 Google Play 中管理或取消。';

  @override
  String get premiumChangeTitle => '更换套餐';

  @override
  String get premiumChangeNote => 'Google Play 会把您的订阅换成您选择的套餐。确认前会显示价格和开始时间。';

  @override
  String get premiumPlayChangeLater => '已完成。新套餐将在当前套餐续订时开始。';

  @override
  String get premiumPlayChangeWaiting => '新套餐将在当前套餐续订时开始。';

  @override
  String get premiumEnterCode => '输入代码';

  @override
  String get premiumKeyChip => '高级版密钥';

  @override
  String get premiumNeedsPlayVersion =>
      '要通过 Google Play 购买，您需要 Google Play 版本的 Fortiva。';

  @override
  String get premiumBuyOnWebsite => '在网站上购买';

  @override
  String get premiumBuyOnWebsiteHint => '在我们的网站上付款即可获得高级版密钥，然后在此处输入。';

  @override
  String get premiumOff => '高级版目前暂停销售。';

  @override
  String get premiumLoadFailed => '无法加载高级版。请检查网络连接后重试。';

  @override
  String get premiumRetry => '重试';

  @override
  String get redeemTitle => '输入代码';

  @override
  String get redeemSubtitle => '高级版密钥或礼品码';

  @override
  String get redeemHint => '代码';

  @override
  String get redeemApply => '使用';

  @override
  String get redeemCancel => '取消';

  @override
  String get redeemInvalid => '这看起来不像是代码。请检查后重试。';

  @override
  String get redeemUnknown => '无法识别此代码。请检查后重试。';

  @override
  String get redeemExpired => '此代码已过期。';

  @override
  String get redeemRevoked => '此代码已失效。';

  @override
  String get redeemMovedTooOften => '此密钥最近在手机之间转移得太频繁。请稍后再试。';

  @override
  String get redeemDevicesFull =>
      '此密钥已在它可用的所有设备上使用。如果其中某个设备丢失或已更换，请在「客服」中联系我们，我们会为您腾出它的位置。';

  @override
  String get redeemExhausted => '此代码已用完。';

  @override
  String get redeemAlreadyUsed => '此手机已使用过此代码。';

  @override
  String get redeemUnmetered => '此手机已拥有无限流量，不需要此代码。';

  @override
  String get redeemRateLimited => '尝试次数过多。请稍等片刻后重试。';

  @override
  String get redeemUnavailable => '此功能目前不可用。请稍后再试。';

  @override
  String get redeemNetwork => '无法连接到服务器。请检查网络连接后重试。';

  @override
  String get redeemFailed => '此代码无效。请检查后重试。';

  @override
  String get redeemMoved => '高级版已转移到此手机。';

  @override
  String redeemPromo(String amount) {
    return '代码已接受。已添加 $amount 额外流量。';
  }

  @override
  String get redeemPromoNoAmount => '代码已接受。已添加额外流量。';

  @override
  String get tvScanTitle => '在手机上打开';

  @override
  String get tvScanBody => '将手机摄像头对准此二维码。';

  @override
  String get refresh => '刷新';

  @override
  String get premiumNotNow => '暂不';

  @override
  String get premiumLimitSheetTitle => '今天的流量已用完';

  @override
  String get premiumLimitWait => '等待重置';

  @override
  String get premiumLimitInvite => '邀请好友获得更多流量';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 个不同的日子',
    );
    return '您接下来邀请的好友在 $_temp0里使用过 Fortiva 后，每天可为您增加 $amount。不会计入今天的流量。';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return '您接下来邀请的好友使用 Fortiva 一段时间后，每天可为您增加 $amount。不会计入今天的流量。';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      '您邀请的好友开始使用 Fortiva 后，会增加您每天的流量。不会计入今天的流量。';

  @override
  String get premiumLimitInvitesFull => '您的邀请已增加到可增加的最多流量。';

  @override
  String get premiumLimitSeeInvites => '查看您的邀请';

  @override
  String get premiumLimitShareAgain => '分享给其他好友';

  @override
  String get premiumLimitHaveKey => '我有高级版密钥';

  @override
  String get premiumNoDailyLimit => '高级版没有每日上限。';

  @override
  String get premiumCalmTitle => '想要取消每日上限吗？';

  @override
  String get premiumCalmBody => '高级版为您提供无限流量。您的免费套餐保持不变。';

  @override
  String get premiumNextStepTitle => '下一步是高级版';

  @override
  String get premiumNextStepBody => '您已拥有最多的免费流量。高级版没有每日上限。';

  @override
  String get premiumLockedTag => '高级版';

  @override
  String premiumLockedTitle(String place) {
    return '使用高级版解锁 $place';
  }

  @override
  String get premiumLockedBody => '此位置仅限高级版。您的免费服务器保持不变。';

  @override
  String get premiumHeadlineLimit => '没有每日上限';

  @override
  String premiumHeadlineLocked(String place) {
    return '使用高级版解锁 $place';
  }

  @override
  String get premiumFreeStays => '没有高级版，免费套餐也能继续使用。';

  @override
  String premiumEndsOn(String date) {
    return '高级版将于 $date 到期';
  }

  @override
  String get premiumRenewBody => '续订即可继续享用无限流量。续订会在您当前的到期日之后增加时间。';

  @override
  String premiumEndedOn(String date) {
    return '高级版已于 $date 到期。您已回到免费套餐。';
  }

  @override
  String get premiumRenew => '续订';

  @override
  String get noticeChannelName => 'Fortiva 消息';

  @override
  String get noticeChannelDescription => '来自 Fortiva 团队的新闻和消息';

  @override
  String get noticesSettingTitle => '通知';

  @override
  String get noticesSettingOn => '已开启。即使应用已关闭，也可以收到 Fortiva 团队的消息。';

  @override
  String get noticesSettingOff => '已关闭。开启后，即使应用已关闭，也能收到 Fortiva 团队的消息。';

  @override
  String get noticesOffCard => '开启通知，即使应用已关闭，也能收到 Fortiva 团队的消息。';

  @override
  String get noticesTurnOn => '开启';

  @override
  String get backgroundCard =>
      '应用关闭时，手机可能会拦下 Fortiva 团队的消息。请允许 Fortiva 在后台运行，以便收到消息。';

  @override
  String get backgroundHint =>
      '在下一个页面选择 Fortiva（如果没有列出，请显示全部应用）。然后将电池使用设为不受限制，或允许它自动启动并在后台运行。';

  @override
  String get backgroundAllow => '允许';

  @override
  String get backgroundNotNow => '以后再说';

  @override
  String get backgroundSettingTitle => '应用关闭时的消息';

  @override
  String get backgroundSettingSubtitle => '允许 Fortiva 在后台运行，应用关闭时也能收到消息。';

  @override
  String get backgroundCardData => '应用关闭时，手机的流量节省程序可能会拦下 Fortiva 团队的消息。';

  @override
  String get backgroundHintData => '在下一个页面开启不受限制的数据使用。';

  @override
  String get apnGuideTitle => '让这张 SIM 卡的连接更稳定';

  @override
  String get apnGuideBody => '您的手机在这张 SIM 卡上没有使用 IPv6。开启后，Fortiva 能更稳定地保持连接。';

  @override
  String get apnGuideShowMe => '查看方法';

  @override
  String get apnGuideNotNow => '暂不';

  @override
  String get apnGuideSheetTitle => '为这张 SIM 卡开启 IPv6';

  @override
  String apnGuideStepOpen(String button) {
    return '点击「$button」（或前往 设置 > 连接 > 移动网络 > 接入点名称）。';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return '点击正在使用的接入点（$apn）。';
  }

  @override
  String get apnGuideStepAccessPointAny => '点击正在使用的接入点。';

  @override
  String get apnGuideStepProtocol => '点击「APN 协议」，然后选择「IPv4/IPv6」。';

  @override
  String get apnGuideStepSave => '保存（三星手机：点击三点菜单，然后点击「保存」）。';

  @override
  String get apnGuideStepRestart => '关闭移动数据，然后重新开启。';

  @override
  String get apnGuideUndo => '如果移动数据无法使用，请把 APN 协议改回 IPv4。';

  @override
  String get apnGuideOpenSettings => '打开 APN 设置';

  @override
  String get homeStallSearching => '连接已停止工作。正在寻找其他路径。';

  @override
  String get homeStalled => '已连接，但没有数据通过';

  @override
  String get peerShareTitle => '帮好友连接';

  @override
  String get peerShareSubtitle => '把连接所需的内容传给好友的手机';

  @override
  String get peerShareBody => '如果好友的 Fortiva 无法连接，对方的手机可以从您的手机获取所需内容。无需网络也能完成。';

  @override
  String peerShareSteps(String action) {
    return '请在对方手机上打开 Fortiva 的设置，点击「$action」。然后把这些二维码逐个给对方看，或直接发送给对方。';
  }

  @override
  String get peerShareLoading => '正在获取最新内容';

  @override
  String get peerShareNothing => '这部手机暂时没有可传递的新内容。请稍后再试。';

  @override
  String peerShareCodeOf(int current, int total) {
    return '第 $current 个二维码，共 $total 个';
  }

  @override
  String get peerSharePrevious => '上一个';

  @override
  String get peerShareNext => '下一个';

  @override
  String get peerShareCopy => '复制';

  @override
  String get peerShareSend => '发送';

  @override
  String get peerShareCopied => '已复制。请粘贴到发给好友的消息里。';

  @override
  String get peerReceiveTitle => '向好友求助';

  @override
  String get peerReceiveSubtitle => '其他方式都连不上时';

  @override
  String peerReceiveBody(String action) {
    return '请让 Fortiva 能正常连接的好友打开应用内的设置，点击「$action」。然后用以下任一方式从对方手机获取。';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return '请让在 Android 或电脑上装有 Fortiva 的好友打开应用内的设置，点击「$action」。然后请对方点击「$copy」，把文字用消息发给您，收到后粘贴到这里。';
  }

  @override
  String get peerReceivePhotograph => '拍摄好友的二维码';

  @override
  String get peerReceivePhotographNext => '拍摄下一个二维码';

  @override
  String peerReceiveProgress(int have, int total) {
    return '已读取 $have 个二维码，共 $total 个';
  }

  @override
  String get peerReceiveFile => '打开好友发来的文件';

  @override
  String get peerReceivePaste => '粘贴好友发来的内容';

  @override
  String get peerReceiveNoCode => '照片中没有找到二维码。请把手机靠近些，让整个二维码都在画面内。';

  @override
  String get peerReceiveRefused => '本应用无法使用这个内容。请让好友重新发送。';

  @override
  String get peerReceiveNotNewer => '您已经有这个内容，或更新的内容。请重新尝试连接，或请其他好友帮忙。';

  @override
  String get peerReceiveTaken => '完成。点击按钮即可连接。';

  @override
  String get peerReceiveUnavailable => '此手机不支持该操作。请换个方式试试。';

  @override
  String get peerReceiveNothingToPaste => '还没有复制任何内容。请先复制好友发来的内容，再点击这里。';

  @override
  String get peerOfferBody => '还是无法连接？如果有好友的 Fortiva 能正常使用，对方可以用自己的手机帮您连接。';

  @override
  String get peerOfferBodyIos => '还是无法连接？在 Android 或电脑上装有 Fortiva 的好友可以帮您连接。';

  @override
  String get peerReceiveAgain => '您已经有这个二维码了。请让好友给您看下一个二维码。';

  @override
  String get peerReceivePasteNotOurs => '您复制的内容并非来自本应用。请复制好友发来的整条消息，然后再试。';

  @override
  String peerReceiveNoPhoto(String action) {
    return '相机应用没有返回照片。请先用相机应用拍照，然后点击「$action」。';
  }

  @override
  String get peerReceiveFileHint => '通过聊天软件收到的文件，可能需要先保存到「下载」文件夹。';

  @override
  String get homeTryingBackup => '其他方式都未能连接。正在尝试备用网络。';

  @override
  String get homeConnectedBackup => '已通过备用网络连接';

  @override
  String get backupNetwork => '备用网络';

  @override
  String get backupNetworkTitle => '备用网络';

  @override
  String get backupNetworkCaption => '在其他方式都无法连接时使用。可能比我们的服务器慢。';

  @override
  String get backupNetworkPlace => '位置自动选择';

  @override
  String get speedTestStart => '开始测试';

  @override
  String get speedTestAgain => '重新测试';

  @override
  String get speedTestRunning => '正在测试';

  @override
  String get speedTestIdle => '看看您现在的网速有多快。';

  @override
  String get speedTestPhasePing => '正在检查响应时间';

  @override
  String get speedTestPhaseDownload => '正在测量下载速度';

  @override
  String get speedTestPhaseUpload => '正在测量上传速度';

  @override
  String get speedTestDone => '测试完成';

  @override
  String get speedTestFailed => '测试未能完成。请检查网络后重试。';

  @override
  String get speedTestUnit => 'Mbps';

  @override
  String get ipAddressLabel => 'IP 地址';

  @override
  String get ipCopied => '地址已复制';

  @override
  String get ipLocation => '位置';

  @override
  String get ipProvider => '网络服务商';

  @override
  String get ipOrganization => '机构';

  @override
  String get ipTimeZone => '时区';

  @override
  String get ipCoordinates => '坐标';

  @override
  String get ipCheckFailed => '无法检查您的地址';

  @override
  String get historyAverage => '平均时长';

  @override
  String get historyRecentDays => '最近活动';

  @override
  String yesterdayAt(String time) {
    return '昨天 $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds 秒';
  }

  @override
  String get stageOwn => 'Fortiva 服务器';

  @override
  String get stageCommunity => '社区服务器';

  @override
  String get stageCommunityIos => 'Fortiva 共享服务器';

  @override
  String stageProgress(int n, int total) {
    return '第 $n 步，共 $total 步';
  }

  @override
  String get stageTryingOwn => '正在尝试 Fortiva 服务器';

  @override
  String get stageTryingCommunity => '正在尝试社区服务器';

  @override
  String get stageTryingCommunityIos => '正在尝试 Fortiva 共享服务器';

  @override
  String get stageOwnFailedTryingCommunity => 'Fortiva 服务器在这里无法连接。正在尝试社区服务器。';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      '您的服务器在这里无法连接。正在尝试 Fortiva 共享服务器。';

  @override
  String stageLastWorked(String server) {
    return '上次可用的服务器：$server';
  }

  @override
  String stageTriedBlocked(int count) {
    return '已尝试 $count 条路径，在这里被屏蔽';
  }

  @override
  String stageTriedFailed(int count) {
    return '已尝试 $count 条路径，均未连接';
  }

  @override
  String get stageNotConnected => '未连接';

  @override
  String get stageConnected => '在这里连接';

  @override
  String get stageSkipped => '这次跳过';

  @override
  String stageMoreToCheck(int count) {
    return '还有 $count 条路径待检查';
  }

  @override
  String stageNextTry(String stage, String time) {
    return '$time 后重试，从$stage开始';
  }

  @override
  String get searchSlowHint => '这可能需要一两分钟。点击按钮可停止搜索。';

  @override
  String get searchStopped => '已停止搜索';

  @override
  String get homeConnectedCommunity => '已通过社区服务器连接';

  @override
  String get stageGettingServers => '正在获取您的服务器';

  @override
  String stageNextTryStarting(String stage) {
    return '正在从$stage开始下一次尝试';
  }

  @override
  String get vpnPermissionDenied =>
      'Android 没有收到 VPN 连接的确认。请重试，并在 Android 询问时选择「确定」。';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app 被设为「始终开启的 VPN」，因此 Android 不允许其他 VPN 启动。请打开 VPN 设置，为 $app 关闭「始终开启的 VPN」，然后重试。';
  }

  @override
  String get vpnPermissionBlocked =>
      'Android 关闭了 VPN 权限请求。如果其他 VPN 应用被设为「始终开启的 VPN」，请在 VPN 设置中关闭它，然后重试。';

  @override
  String get vpnPermissionUnavailable =>
      '此设备没有显示 VPN 权限请求。如果其他 VPN 应用被设为「始终开启的 VPN」，请将其关闭。有些电视盒子完全不允许 VPN 应用。';

  @override
  String get vpnPermissionGrantedNoLink => 'Android 已允许 VPN 连接。请重试以连接。';

  @override
  String get vpnPermissionTryAgain => '重试';

  @override
  String get trayOpen => '打开 Fortiva VPN';

  @override
  String get trayQuit => '退出 Fortiva VPN';

  @override
  String get trayStillRunning => 'Fortiva VPN 仍在运行。可通过它的图标打开、断开连接或退出。';

  @override
  String get eventGiftTitle => '送你一份礼物';

  @override
  String eventGiftBody(String amount, String date) {
    return '在 $date 前，每天额外获得 $amount 流量。';
  }

  @override
  String get eventGiftButton => '领取礼物';

  @override
  String eventGiftAdded(String amount, String date) {
    return '礼物已添加。在 $date 前每天额外获得 $amount 流量。';
  }

  @override
  String get eventGiftWaiting => '你的礼物等你领取';

  @override
  String get eventGiftGetIt => '领取';

  @override
  String get eventGiftTryAgain => '礼物未能添加。请重试。';

  @override
  String get eventGiftClose => '关闭';

  @override
  String eventGiftQuotaPart(String amount) {
    return '含每日 $amount 礼物';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days 天',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return '领取 $days高级版，当前高级版到期后开始。请在 $date 前领取。';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return '礼物已添加：$days高级版。';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return '高级版现在可用至 $date。';
  }

  @override
  String codeTermsTitle(String code) {
    return '代码 $code';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '每天多 $amount 流量，持续 $days 天',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return '每天多 $amount 流量';
  }

  @override
  String codeDiscountLine(int percent) {
    return '高级版 $percent% 折扣';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '前 $months 个月高级版 $percent% 折扣',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return '请在 $date 前购买高级版以享受折扣。';
  }

  @override
  String get codeNewSubscribers => '仅限从未开通过高级版的用户。';

  @override
  String get codeNothingHere => '此代码在这台设备上不增加任何内容。输入它可以支持其创作者。';

  @override
  String codeUntil(String date) {
    return '此代码可输入至 $date。';
  }

  @override
  String codeTermsChange(String date) {
    return '其条款将于 $date 变更。';
  }

  @override
  String get codeEnded => '此代码已结束。';

  @override
  String get codePaused => '此代码已暂停，请稍后再试。';

  @override
  String get codeNotStarted => '此代码尚未开始。';

  @override
  String get codeAlreadyUsed => '这台设备已在使用此代码。';

  @override
  String get codeOneOnly => '这台设备已在使用其他创作者的代码。';

  @override
  String get codeNotEligible => '此代码仅限 Fortiva 新用户。';

  @override
  String get codeApplied => '代码已使用。';

  @override
  String codeAppliedGift(String amount, String date) {
    return '代码已使用。每天多 $amount 流量，至 $date。';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return '代码已使用。高级版 $percent% 折扣，至 $date。';
  }

  @override
  String get creatorCodeEnter => '输入创作者代码';

  @override
  String get creatorCodeLine => '来自视频或帖子的代码';

  @override
  String yourCodeTitle(String code) {
    return '你的代码：$code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return '每天多 $amount 流量，至 $date';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '高级版 $percent% 折扣，至 $date';
  }

  @override
  String get yourCodeSupports => '你正在支持此代码的创作者。';

  @override
  String get codeOfferLine => '使用创作者代码的价格。';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '之后 $count 个月每月 $price。',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere => '使用创作者代码的价格在此处不可用。这是常规价格。';

  @override
  String get codeOfferNotHereDiscount => '使用创作者代码的价格在此处不可用。';
}
