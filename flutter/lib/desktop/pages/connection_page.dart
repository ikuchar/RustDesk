// main window right pane

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/uu_desktop_home_widgets.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/autocomplete.dart';
import '../../models/platform_model.dart';

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget({
    Key? key,
    this.onSvcStatusChanged,
    this.compact = false,
  }) : super(key: key);

  final VoidCallback? onSvcStatusChanged;
  final bool compact;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;

  double get em => widget.compact ? 12.0 : 14.0;
  double? get height =>
      (bind.isIncomingOnly() || widget.compact) ? null : em * 3;

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Text(translate("Start service"),
                      style: TextStyle(
                          decoration: TextDecoration.underline, fontSize: em)))
              .marginOnly(left: em),
        );

    setupServerWidget() => Flexible(
          child: Offstage(
            offstage: !(!_svcStopped.value &&
                stateGlobal.svcStatus.value == SvcStatus.ready &&
                _svcIsUsingPublicServer.value),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(', ', style: TextStyle(fontSize: em)),
                Flexible(
                  child: InkWell(
                    onTap: onUsePublicServerGuide,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            translate('setup_server_tip'),
                            style: TextStyle(
                                decoration: TextDecoration.underline,
                                fontSize: em),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              ],
            ),
          ),
        );

    basicWidget() {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final isReady =
          !_svcStopped.value && stateGlobal.svcStatus.value == SvcStatus.ready;
      final isWarn = _svcStopped.value ||
          stateGlobal.svcStatus.value == SvcStatus.connecting;
      final dotColor = isWarn
          ? const Color(0xFFF59E0B)
          : (isReady ? const Color(0xFF10B981) : const Color(0xFFEF4444));
      final pillBg = isDark
          ? dotColor.withOpacity(0.14)
          : dotColor.withOpacity(0.1);

      if (widget.compact) {
        RemoteAssistController.ensureInit();
        final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
                .toLowerCase()
                .startsWith('zh') ||
            bind
                .mainGetLocalOption(key: 'lang')
                .toLowerCase()
                .startsWith('zh') ||
            bind.mainGetLocalOption(key: 'lang').isEmpty;
        final assistAllowed = RemoteAssistController.allowed.value;
        final controlledCount = stateGlobal.videoConnCount.value;
        final isBeingControlled = controlledCount > 0;
        final isNetworkFailed = stateGlobal.svcStatus.value == SvcStatus.notReady;

        if (!isBeingControlled && !isNetworkFailed && assistAllowed) {
          return const SizedBox.shrink();
        }

        final compactDotColor = isBeingControlled
            ? const Color(0xFF2563EB)
            : (isNetworkFailed
                ? const Color(0xFFEF4444)
                : const Color(0xFFF59E0B));
        final compactBg = isDark
            ? compactDotColor.withOpacity(0.16)
            : compactDotColor.withOpacity(0.10);
        final statusText = isBeingControlled
            ? (isZh
                ? (controlledCount > 1
                    ? '正在被远程控制 ($controlledCount)'
                    : '正在被远程控制')
                : 'Being Controlled')
            : (isNetworkFailed
                ? (isZh ? '网络连接失败' : 'Network Disconnected')
                : (isZh ? '已关闭远程协助' : 'Remote assistance off'));
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: compactBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: compactDotColor.withOpacity(0.24)),
          ),
          child: Row(
            children: [
              Container(
                height: 7,
                width: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: compactDotColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: em),
                ),
              ),
            ],
          ),
        );
      }

      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: dotColor.withOpacity(0.28)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 8,
                  width: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  constraints: isIncomingOnly
                      ? const BoxConstraints(maxWidth: 200)
                      : null,
                  child: _buildConnStatusMsg(),
                ),
              ],
            ),
          ).marginOnly(left: 20),
          if (!isIncomingOnly) startServiceWidget(),
          // Self-hosted custom UI: hide public server pricing banner by default.
          if (!isIncomingOnly && false) setupServerWidget(),
        ],
      );
    }

    return Container(
      height: height,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg() {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: em),
    );
  }

  updateStatus() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    final statusNum = status['status_num'] as int;
    if (statusNum == 0) {
      stateGlobal.svcStatus.value = SvcStatus.connecting;
    } else if (statusNum == -1) {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    } else if (statusNum == 1) {
      stateGlobal.svcStatus.value = SvcStatus.ready;
    } else {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    _svcIsUsingPublicServer.value = await bind.mainIsUsingPublicServer();
    try {
      stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
    } catch (_) {}
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  const ConnectionPage({Key? key, this.localDeskCard}) : super(key: key);

  final Widget? localDeskCard;

  static void Function(SettingsTabKey initialTab)? openSettingsInPane;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage>
    with SingleTickerProviderStateMixin, WindowListener {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  UuNavSection _navSection = UuNavSection.startAssist;
  String? _selectedPeerId;
  SettingsTabKey _settingsInitialTab = SettingsTabKey.general;
  Timer? _sidebarOnlineTimer;
  Worker? _userLoginWorker;
  String _myId = '';
  String _lastSyncedAccountPeerIds = '';

  bool _isLocalDevice(Peer peer) {
    final normalized = trimID(peer.id);
    final currentMyId =
        _myId.isNotEmpty ? _myId : trimID(gFFI.serverModel.serverId.text);
    if (normalized.isNotEmpty &&
        currentMyId.isNotEmpty &&
        normalized == currentMyId) {
      return true;
    }
    if (Platform.isWindows) {
      final localHost = Platform.localHostname.trim().toLowerCase();
      final peerHost = peer.hostname.trim().toLowerCase();
      if (localHost.isNotEmpty && peerHost.isNotEmpty && peerHost == localHost) {
        return true;
      }
    }
    return false;
  }

  String _deviceDedupKey(Peer peer) {
    final host = peer.hostname.trim().toLowerCase();
    if (host.isNotEmpty) {
      final plat = peer.platform.trim().toLowerCase();
      return 'host:$host|$plat';
    }
    return 'id:${trimID(peer.id)}';
  }

  List<Peer> _dedupPeersByDevice(Iterable<Peer> source,
      {bool excludeLocal = false}) {
    final byKey = <String, Peer>{};
    final currentMyId =
        _myId.isNotEmpty ? _myId : trimID(gFFI.serverModel.serverId.text);
    for (final p in source) {
      if (p.id.isEmpty) continue;
      if (excludeLocal && _isLocalDevice(p)) continue;
      final key = _deviceDedupKey(p);
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = p;
      } else {
        // Prefer exact current local ID, then online peer, then newer entry.
        final pIsCurLocal =
            currentMyId.isNotEmpty && trimID(p.id) == currentMyId;
        final eIsCurLocal =
            currentMyId.isNotEmpty && trimID(existing.id) == currentMyId;
        if (pIsCurLocal && !eIsCurLocal) {
          byKey[key] = p;
        } else if (!eIsCurLocal && p.online && !existing.online) {
          byKey[key] = p;
        }
      }
    }
    return byKey.values.toList();
  }

  List<Peer> _collectAccountPeers({bool excludeLocal = false}) {
    if (!gFFI.userModel.isLogin) {
      return const [];
    }
    final abPeers = gFFI.abModel.peersModel.peers;
    final groupPeers = gFFI.groupModel.peersModel.peers;
    final combined = <Peer>[];
    final abIndexById = <String, int>{};
    for (final p in abPeers) {
      abIndexById[trimID(p.id)] = combined.length;
      combined.add(p);
    }
    for (final g in groupPeers) {
      final id = trimID(g.id);
      final idx = id.isEmpty ? null : abIndexById[id];
      if (idx == null) {
        combined.add(g);
        continue;
      }
      // Same peer already present from the address book (which carries the
      // synced remark): keep it and fill in any missing device info.
      final base = combined[idx];
      if ((base.hostname.trim().isEmpty && g.hostname.trim().isNotEmpty) ||
          (base.platform.trim().isEmpty && g.platform.trim().isNotEmpty) ||
          (base.username.trim().isEmpty && g.username.trim().isNotEmpty)) {
        final merged = Peer.copy(base);
        if (merged.hostname.trim().isEmpty) merged.hostname = g.hostname;
        if (merged.platform.trim().isEmpty) merged.platform = g.platform;
        if (merged.username.trim().isEmpty) merged.username = g.username;
        combined[idx] = merged;
      }
    }
    final result = _dedupPeersByDevice(combined, excludeLocal: excludeLocal);
    result.sort((a, b) {
      final aLocal = _isLocalDevice(a);
      final bLocal = _isLocalDevice(b);
      if (aLocal != bLocal) return aLocal ? -1 : 1;
      if (a.online != b.online) return a.online ? -1 : 1;
      return peerDisplayName(a, isLocal: aLocal)
          .toLowerCase()
          .compareTo(peerDisplayName(b, isLocal: bLocal).toLowerCase());
    });
    return result;
  }

  List<Peer> _collectRecentPeers() {
    return _dedupPeersByDevice(gFFI.recentPeersModel.peers);
  }

  List<Peer> _collectFavoritePeers() {
    return _dedupPeersByDevice(gFFI.favoritePeersModel.peers);
  }

  List<Peer> _collectDiscoveredPeers() {
    final peers =
        _dedupPeersByDevice(gFFI.lanPeersModel.peers, excludeLocal: true);
    final knownById = <String, Peer>{};
    for (final list in [
      gFFI.abModel.peersModel.peers,
      gFFI.groupModel.peersModel.peers,
      gFFI.favoritePeersModel.peers,
      gFFI.recentPeersModel.peers,
    ]) {
      for (final p in list) {
        final pid = trimID(p.id);
        if (pid.isNotEmpty && p.hostname.trim().isNotEmpty) {
          knownById.putIfAbsent(pid, () => p);
        }
      }
    }
    return peers.map((p) {
      final host = p.hostname.trim();
      final known = knownById[trimID(p.id)];
      if (known != null) {
        final knownHost = known.hostname.trim();
        if (knownHost.isNotEmpty &&
            host.toLowerCase() == knownHost.toLowerCase() &&
            host == host.toLowerCase() &&
            knownHost != knownHost.toLowerCase()) {
          return Peer.copy(p)..hostname = knownHost;
        }
      }
      return p;
    }).toList();
  }

  Peer? _findPeerById(String? peerId) {
    if (peerId == null || peerId.isEmpty) return null;
    for (final list in [
      _collectAccountPeers(),
      _collectFavoritePeers(),
      _collectRecentPeers(),
      _collectDiscoveredPeers(),
    ]) {
      final found = list.firstWhereOrNull((p) => p.id == peerId);
      if (found != null) return found;
    }
    return null;
  }

  void _syncAccountPeerIds() {
    if (isWeb) return;
    final ids = gFFI.userModel.isLogin
        ? _collectAccountPeers()
            .map((p) => trimID(p.id))
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList()
        : <String>[];
    ids.sort();
    final joined = ids.join(',');
    if (joined != _lastSyncedAccountPeerIds) {
      _lastSyncedAccountPeerIds = joined;
      bind.mainSetLocalOption(key: 'uu-account-peer-ids', value: joined);
    }
  }

  void _onPeersUpdated() {
    if (!mounted) return;
    _syncAccountPeerIds();
    setState(() {
      if (_navSection == UuNavSection.deviceDetail &&
          _findPeerById(_selectedPeerId) == null) {
        _navSection = UuNavSection.allDevices;
        _selectedPeerId = null;
      }
    });
  }

  void _queryVisibleOnlines() {
    final ids = <String>{};
    for (final p in _collectAccountPeers().take(20)) {
      ids.add(p.id);
    }
    if (_navSection == UuNavSection.recentDevices) {
      for (final p in _collectRecentPeers().take(20)) {
        ids.add(p.id);
      }
    } else if (_navSection == UuNavSection.favorites) {
      for (final p in _collectFavoritePeers().take(20)) {
        ids.add(p.id);
      }
    } else if (_navSection == UuNavSection.deviceDetail &&
        _selectedPeerId != null) {
      ids.add(_selectedPeerId!);
    }
    if (ids.isNotEmpty) {
      bind.queryOnlines(ids: ids.toList());
    }
  }

  Future<void> _refreshAccountDevices() async {
    if (!gFFI.userModel.isLogin) return;
    await Future.wait([
      gFFI.abModel.pullAb(force: ForcePullAb.listAndCurrent, quiet: true),
      gFFI.groupModel.pull(force: true, quiet: true),
    ]);
    _queryVisibleOnlines();
  }

  @override
  void initState() {
    super.initState();
    ConnectionPage.openSettingsInPane = (SettingsTabKey initialTab) {
      if (!mounted) return;
      setState(() {
        _settingsInitialTab = initialTab;
        _navSection = UuNavSection.settings;
      });
    };
    _allPeersLoader.init(setState);
    bind.mainGetMyId().then((id) {
      final normalized = trimID(id);
      if (mounted && normalized.isNotEmpty && normalized != _myId) {
        setState(() => _myId = normalized);
      }
    });
    gFFI.abModel.peersModel.addListener(_onPeersUpdated);
    gFFI.groupModel.peersModel.addListener(_onPeersUpdated);
    gFFI.recentPeersModel.addListener(_onPeersUpdated);
    gFFI.favoritePeersModel.addListener(_onPeersUpdated);
    gFFI.lanPeersModel.addListener(_onPeersUpdated);
    gFFI.serverModel.addListener(_onPeersUpdated);
    _userLoginWorker = ever(gFFI.userModel.userName, (_) {
      _onPeersUpdated();
      if (gFFI.userModel.isLogin) {
        _refreshAccountDevices();
      }
    });
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    if (gFFI.userModel.isLogin) {
      _refreshAccountDevices();
    }
    _sidebarOnlineTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      _queryVisibleOnlines();
    });
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) _queryVisibleOnlines();
    });
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (mounted && lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
            _idEditingController.text = _idController.text;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    ConnectionPage.openSettingsInPane = null;
    _sidebarOnlineTimer?.cancel();
    _userLoginWorker?.dispose();
    gFFI.abModel.peersModel.removeListener(_onPeersUpdated);
    gFFI.groupModel.peersModel.removeListener(_onPeersUpdated);
    gFFI.recentPeersModel.removeListener(_onPeersUpdated);
    gFFI.favoritePeersModel.removeListener(_onPeersUpdated);
    gFFI.lanPeersModel.removeListener(_onPeersUpdated);
    gFFI.serverModel.removeListener(_onPeersUpdated);
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = UuPalette(isDark);
    final sidebarAccountPeers = _collectAccountPeers(excludeLocal: true);

    return Container(
      color: palette.canvasBg,
      child: Row(
        children: [
          UuDesktopSidebar(
            devices: sidebarAccountPeers,
            currentSection: _navSection,
            selectedPeerId: _selectedPeerId,
            onSelectDevice: (peer) {
              setState(() {
                _navSection = UuNavSection.deviceDetail;
                _selectedPeerId = peer.id;
              });
              _queryVisibleOnlines();
            },
            onConnectDevice: (peer) => connect(context, peer.id),
            onSelectAllDevices: () {
              setState(() {
                _navSection = UuNavSection.allDevices;
              });
              if (gFFI.userModel.isLogin) {
                _refreshAccountDevices();
              }
            },
            onSelectStartAssist: () {
              setState(() {
                _navSection = UuNavSection.startAssist;
              });
            },
            onSelectRecent: () {
              setState(() {
                _navSection = UuNavSection.recentDevices;
              });
              bind.mainLoadRecentPeers();
              _queryVisibleOnlines();
            },
            onSelectDiscovered: () {
              setState(() {
                _navSection = UuNavSection.discoveredDevices;
              });
              bind.mainDiscover();
            },
            onSelectFavorites: () {
              setState(() {
                _navSection = UuNavSection.favorites;
              });
              bind.mainLoadFavPeers();
              _queryVisibleOnlines();
            },
            onSelectSettings: () {
              setState(() {
                _navSection = UuNavSection.settings;
              });
            },
            statusWidget: isOutgoingOnly
                ? null
                : const OnlineStatusWidget(compact: true),
          ),
          Expanded(
            child: _buildAnimatedMainContent(
                context, sidebarAccountPeers, palette),
          ),
        ],
      ),
    );
  }

  Widget _buildAnimatedMainContent(
      BuildContext context, List<Peer> accountPeers, UuPalette palette) {
    final sectionKey = _navSection == UuNavSection.deviceDetail
        ? '${_navSection.name}:${_selectedPeerId ?? ''}'
        : _navSection.name;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    // Fade-through without movement: the outgoing pane fades out quickly and
    // the incoming one fades in on the same spot. Non-hierarchical switches
    // (sidebar sections) should not slide — sliding made whole panes appear
    // to jitter while heavy content was being built.
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      reverseDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 110),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topLeft,
        fit: StackFit.expand,
        children: <Widget>[
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: KeyedSubtree(
        key: ValueKey<String>(sectionKey),
        child: _buildMainContent(context, accountPeers, palette),
      ),
    );
  }

  Widget _buildMainContent(
      BuildContext context, List<Peer> accountPeers, UuPalette palette) {
    if (_navSection == UuNavSection.settings) {
      return DesktopSettingPage(
        key: const ValueKey(kTabLabelSettingPage),
        initialTabkey: _settingsInitialTab,
      );
    }

    if (_navSection == UuNavSection.deviceDetail) {
      final peer = _findPeerById(_selectedPeerId);
      if (peer != null) {
        return UuDeviceDetailView(
          peer: peer,
          onOpenStartAssist: () {
            setState(() {
              _navSection = UuNavSection.startAssist;
            });
          },
          onPeerChanged: () {
            if (mounted) setState(() {});
            bind.mainLoadRecentPeers();
            bind.mainLoadFavPeers();
            if (gFFI.userModel.isLogin) {
              _refreshAccountDevices();
            }
          },
        );
      }
    }

    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;

    if (_navSection == UuNavSection.allDevices) {
      return Obx(() {
        final loggedIn = gFFI.userModel.userName.value.isNotEmpty;
        final loading = gFFI.abModel.currentAbLoading.value ||
            gFFI.groupModel.groupLoading.value;
        return UuAllDevicesView(
          isLoggedIn: loggedIn,
          devices:
              loggedIn ? _collectAccountPeers(excludeLocal: false) : const [],
          isLocalDevice: _isLocalDevice,
          isLoading: loading,
          onRefresh: _refreshAccountDevices,
          onSelectDevice: (peer) {
            setState(() {
              _navSection = UuNavSection.deviceDetail;
              _selectedPeerId = peer.id;
            });
            _queryVisibleOnlines();
          },
          onConnectDevice: (peer) => connect(context, peer.id),
          onPeerChanged: () {
            if (mounted) setState(() {});
            bind.mainLoadRecentPeers();
            bind.mainLoadFavPeers();
            _refreshAccountDevices();
          },
        );
      });
    }

    if (_navSection == UuNavSection.recentDevices) {
      return UuPeerListView(
        title: isZh ? '最近访问' : translate('Recent Sessions'),
        subtitle: isZh
            ? '最近连接过的远程设备历史记录'
            : 'Recently connected remote devices',
        emptyTitle: isZh ? '暂无最近访问记录' : 'No recent sessions',
        emptySubtitle: isZh
            ? '发起远程协助后，对方设备会出现在这里'
            : 'Devices you connect to will appear here',
        emptyIcon: Icons.history_rounded,
        peers: _collectRecentPeers(),
        allowRemove: true,
        onSelectDevice: (peer) {
          setState(() {
            _navSection = UuNavSection.deviceDetail;
            _selectedPeerId = peer.id;
          });
          _queryVisibleOnlines();
        },
        onConnectDevice: (peer) => connect(context, peer.id),
        onPeerChanged: () {
          bind.mainLoadRecentPeers();
          bind.mainLoadFavPeers();
          setState(() {});
        },
      );
    }

    if (_navSection == UuNavSection.discoveredDevices) {
      return UuPeerListView(
        title: isZh ? '发现' : translate('Discovered'),
        subtitle: isZh
            ? '同一局域网内自动发现的在线设备'
            : 'Devices discovered on your local network',
        emptyTitle: isZh ? '暂未发现局域网设备' : 'No discovered devices',
        emptySubtitle: isZh
            ? '请确保对方设备与本机处于同一局域网并开启了局域网发现'
            : 'Make sure other devices are on the same LAN with discovery enabled',
        emptyIcon: Icons.radar_rounded,
        peers: _collectDiscoveredPeers(),
        showRefresh: true,
        onRefresh: () => bind.mainDiscover(),
        onSelectDevice: (peer) {
          setState(() {
            _navSection = UuNavSection.deviceDetail;
            _selectedPeerId = peer.id;
          });
        },
        onConnectDevice: (peer) => connect(context, peer.id),
        onPeerChanged: () {
          bind.mainLoadFavPeers();
          setState(() {});
        },
      );
    }

    if (_navSection == UuNavSection.favorites) {
      return UuPeerListView(
        title: isZh ? '收藏设备' : translate('Favorites'),
        subtitle: isZh
            ? '已收藏的常用远程设备'
            : 'Your bookmarked remote devices',
        emptyTitle: isZh ? '暂无收藏设备' : 'No favorite devices',
        emptySubtitle: isZh
            ? '在设备菜单中点击「收藏设备」即可快速访问'
            : 'Bookmark a device from its menu for quick access',
        emptyIcon: Icons.bookmark_border_rounded,
        peers: _collectFavoritePeers(),
        allowRemove: true,
        isFavoritesPage: true,
        onSelectDevice: (peer) {
          setState(() {
            _navSection = UuNavSection.deviceDetail;
            _selectedPeerId = peer.id;
          });
          _queryVisibleOnlines();
        },
        onConnectDevice: (peer) => connect(context, peer.id),
        onPeerChanged: () {
          bind.mainLoadFavPeers();
          setState(() {});
        },
      );
    }

    // Start Assistance view: 平铺式布局（远程协助本机 -> 远程协助他人 -> 最近连接）
    return Container(
      color: palette.canvasBg,
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(36, 28, 36, 28),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.localDeskCard != null) ...[
                  widget.localDeskCard!,
                  const SizedBox(height: 36),
                ],
                _buildRemoteIDTextField(context, isZh),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  Widget _buildQuickModeChip({
    required BuildContext context,
    required String svgIcon,
    required String label,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chipBg =
        isDark ? const Color(0xFF11141B) : const Color(0xFFF6F8FC);
    final chipBorder =
        isDark ? const Color(0xFF262C3A) : const Color(0xFFE2E8F0);
    final textColor =
        Theme.of(context).textTheme.bodyMedium?.color?.withOpacity(0.8);

    final chipHoverBg =
        isDark ? const Color(0xFF1A2233) : const Color(0xFFEEF4FF);
    final chipHoverBorder = MyTheme.accent.withOpacity(0.4);

    return UuHoverBox(
      borderRadius: 8,
      color: chipBg,
      hoverColor: chipHoverBg,
      borderColor: chipBorder,
      hoverBorderColor: chipHoverBorder,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          UuSvgIcon(svgIcon, size: 14, color: MyTheme.accent),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context, bool isZh) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor =
        isDark ? const Color(0xFF262C3A) : const Color(0xFFE2E8F0);
    final dividerColor =
        isDark ? const Color(0xFF222938) : const Color(0xFFECEFF4);
    final inputBg =
        isDark ? const Color(0xFF141821) : const Color(0xFFF6F8FC);
    final recentPeers = _collectRecentPeers();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isZh ? '远程协助他人' : translate('Control Remote Desktop'),
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).textTheme.titleLarge?.color,
          ),
        ).marginOnly(bottom: 16),
        Obx(() => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 50,
              padding: const EdgeInsets.fromLTRB(4, 0, 6, 0),
              decoration: BoxDecoration(
                color: inputBg,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: _idInputFocused.value ? MyTheme.accent : borderColor,
                  width: 1.5,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                    Expanded(
                      child: RawAutocomplete<Peer>(
                        optionsBuilder: (TextEditingValue textEditingValue) {
                          if (textEditingValue.text == '') {
                            _autocompleteOpts = const Iterable<Peer>.empty();
                          } else if (_allPeersLoader.peers.isEmpty &&
                              !_allPeersLoader.isPeersLoaded) {
                            Peer emptyPeer = Peer(
                              id: '',
                              username: '',
                              hostname: '',
                              alias: '',
                              platform: '',
                              tags: [],
                              hash: '',
                              password: '',
                              forceAlwaysRelay: false,
                              rdpPort: '',
                              rdpUsername: '',
                              loginName: '',
                              device_group_name: '',
                              note: '',
                            );
                            _autocompleteOpts = [emptyPeer];
                          } else {
                            String textWithoutSpaces =
                                textEditingValue.text.replaceAll(" ", "");
                            if (int.tryParse(textWithoutSpaces) != null) {
                              textEditingValue = TextEditingValue(
                                text: textWithoutSpaces,
                                selection: textEditingValue.selection,
                              );
                            }
                            String textToFind =
                                textEditingValue.text.toLowerCase();
                            _autocompleteOpts = _allPeersLoader.peers
                                .where((peer) =>
                                    peer.id
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.username
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.hostname
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.alias
                                        .toLowerCase()
                                        .contains(textToFind))
                                .toList();
                            _allPeersLoader.queryOnlines(_autocompleteOpts);
                          }
                          return _autocompleteOpts;
                        },
                        focusNode: _idFocusNode,
                        textEditingController: _idEditingController,
                        fieldViewBuilder: (
                          BuildContext context,
                          TextEditingController fieldTextEditingController,
                          FocusNode fieldFocusNode,
                          VoidCallback onFieldSubmitted,
                        ) {
                          if (fieldTextEditingController.text !=
                              _idController.text) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted &&
                                  fieldTextEditingController.text !=
                                      _idController.text) {
                                updateTextAndPreserveSelection(
                                    fieldTextEditingController,
                                    _idController.text);
                              }
                            });
                          }
                          return Obx(() => TextField(
                                autocorrect: false,
                                enableSuggestions: false,
                                keyboardType: TextInputType.visiblePassword,
                                focusNode: fieldFocusNode,
                                style: const TextStyle(
                                  fontFamily: 'WorkSans',
                                  fontSize: 20,
                                  fontWeight: FontWeight.w500,
                                  height: 1.3,
                                ),
                                maxLines: 1,
                                cursorColor: MyTheme.accent,
                                decoration: InputDecoration(
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  counterText: '',
                                  isDense: true,
                                  hintText: _idInputFocused.value
                                      ? null
                                      : translate('Enter Remote ID'),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                ),
                                controller: fieldTextEditingController,
                                inputFormatters: [IDTextInputFormatter()],
                                onChanged: (v) {
                                  _idController.id = v;
                                },
                                onSubmitted: (_) {
                                  onConnect();
                                },
                              ).workaroundFreezeLinuxMint());
                        },
                        onSelected: (option) {
                          setState(() {
                            _idController.id = option.id;
                            FocusScope.of(context).unfocus();
                          });
                        },
                        optionsViewBuilder: (BuildContext context,
                            AutocompleteOnSelected<Peer> onSelected,
                            Iterable<Peer> options) {
                          options = _autocompleteOpts;
                          double maxHeight = options.length * 50;
                          if (options.length == 1) {
                            maxHeight = 52;
                          } else if (options.length == 3) {
                            maxHeight = 146;
                          } else if (options.length == 4) {
                            maxHeight = 193;
                          }
                          maxHeight = maxHeight.clamp(0, 200);

                          return Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              decoration: BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.18),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Material(
                                  elevation: 4,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: maxHeight,
                                      maxWidth: 360,
                                    ),
                                    child: _allPeersLoader.peers.isEmpty &&
                                            !_allPeersLoader.isPeersLoaded
                                        ? const SizedBox(
                                            height: 80,
                                            child: Center(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          )
                                        : Padding(
                                            padding:
                                                const EdgeInsets.only(top: 5),
                                            child: ListView(
                                              children: options
                                                  .map((peer) =>
                                                      AutocompletePeerTile(
                                                          onSelect: () =>
                                                              onSelected(peer),
                                                          peer: peer))
                                                  .toList(),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 36,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: MyTheme.accent,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: () {
                          onConnect();
                        },
                        icon: const UuSvgIcon('monitor',
                            size: 15, color: Colors.white),
                        label: Text(
                          translate("Connect"),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildQuickModeChip(
                context: context,
                svgIcon: 'folder',
                label: translate('Transfer file'),
                onTap: () => onConnect(isFileTransfer: true),
              ),
              if (!isTerminalMenuHidden())
                _buildQuickModeChip(
                  context: context,
                  svgIcon: 'terminal',
                  label: translate('Terminal'),
                  onTap: () => onConnect(isTerminal: true),
                ),
              if (isDesktop && !isTcpTunnelingMenuHidden())
                _buildQuickModeChip(
                  context: context,
                  svgIcon: 'network',
                  label: translate('TCP tunneling'),
                  onTap: () => onConnect(isTcpTunneling: true),
                ),
              if (!isViewCameraMenuHidden())
                _buildQuickModeChip(
                  context: context,
                  svgIcon: 'video',
                  label: translate('View camera'),
                  onTap: () => onConnect(isViewCamera: true),
                ),
            ],
          ),
          if (recentPeers.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 28, bottom: 18),
              child: Container(height: 1, color: dividerColor),
            ),
            _buildRecentConnectionsSection(
                context, recentPeers, isZh, isDark, borderColor),
          ],
        ],
      );
  }

  Widget _buildRecentConnectionsSection(
    BuildContext context,
    List<Peer> recentPeers,
    bool isZh,
    bool isDark,
    Color borderColor,
  ) {
    final textPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final chipBg =
        isDark ? const Color(0xFF11141B) : const Color(0xFFF8FAFC);

    Future<void> clearAllRecent() async {
      for (final p in recentPeers) {
        await bind.mainRemovePeer(id: p.id);
      }
      bind.mainLoadRecentPeers();
      if (mounted) setState(() {});
    }

    Future<void> toggleFav(Peer peer) async {
      final favs = (await bind.mainGetFav()).toList();
      if (favs.contains(peer.id)) {
        favs.remove(peer.id);
      } else {
        favs.add(peer.id);
      }
      await bind.mainStoreFav(favs: favs);
      bind.mainLoadFavPeers();
      if (mounted) setState(() {});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              isZh ? '最近连接' : translate('Recent Sessions'),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: textPrimary,
              ),
            ),
            const Spacer(),
            if (recentPeers.isNotEmpty)
              UuHoverBox(
                borderRadius: 6,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                onTap: clearAllRecent,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UuSvgIcon('trash-2', size: 13.5, color: textSecondary),
                    const SizedBox(width: 4),
                    Text(
                      isZh ? '清除记录' : 'Clear',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (recentPeers.isEmpty)
          Text(
            isZh ? '暂无最近连接记录' : 'No recent connections',
            style: TextStyle(fontSize: 12.5, color: textSecondary),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: recentPeers.take(12).map((peer) {
              final isFav =
                  gFFI.favoritePeersModel.peers.any((e) => e.id == peer.id);
              final label = peer.alias.trim().isNotEmpty
                  ? peer.alias.trim()
                  : formatID(peer.id);
              final chipHoverBg = isDark
                  ? const Color(0xFF1A2233)
                  : const Color(0xFFEEF4FF);
              return UuHoverBox(
                borderRadius: 8,
                color: chipBg,
                hoverColor: chipHoverBg,
                borderColor: borderColor,
                hoverBorderColor: MyTheme.accent.withOpacity(0.4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                onTap: () {
                  setState(() {
                    _idController.id = peer.id;
                    _idEditingController.text = _idController.text;
                  });
                },
                onDoubleTap: () => connect(context, peer.id),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UuHoverBox(
                      borderRadius: 4,
                      padding: const EdgeInsets.all(2),
                      onTap: () => toggleFav(peer),
                      child: Icon(
                        isFav
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 15,
                        color: isFav
                            ? const Color(0xFFF59E0B)
                            : textSecondary.withOpacity(0.7),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(width: 5),
                    UuHoverBox(
                      borderRadius: 4,
                      padding: const EdgeInsets.all(2),
                      onTap: () async {
                        await bind.mainRemovePeer(id: peer.id);
                        bind.mainLoadRecentPeers();
                        if (mounted) setState(() {});
                      },
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: textSecondary.withOpacity(0.75),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
      ],
    );
  }
}
