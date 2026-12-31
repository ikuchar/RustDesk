// original cm window in Sciter version.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/audio_input.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/desktop/widgets/windows_cm_window_position.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/cm_file_model.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:percent_indicator/linear_percent_indicator.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../common.dart';
import '../../common/widgets/chat_page.dart';
import '../../models/file_model.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';

/// Set only by this window's own close control, and only once the user has confirmed. Any other
/// way the window can go - a session logout closing every window, the window manager, a native
/// title-bar button this app does not draw - leaves it false, which is the honest answer:
/// nothing in that close says who asked for it. It lives at file scope because the control that
/// sets it (`ConnectionManagerState`) and the handler that reads it (`_DesktopServerPageState`)
/// are different widgets.
bool _cmClosedByOperator = false;

class DesktopServerPage extends StatefulWidget {
  const DesktopServerPage({Key? key}) : super(key: key);

  @override
  State<DesktopServerPage> createState() => _DesktopServerPageState();
}

class _DesktopServerPageState extends State<DesktopServerPage>
    with WindowListener, AutomaticKeepAliveClientMixin {
  final tabController = gFFI.serverModel.tabController;

  _DesktopServerPageState() {
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, "");
    Get.put<DesktopTabController>(tabController);
    tabController.onRemoved = (_, id) {
      onRemoveId(id);
    };
  }

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    _clearCmActiveInfoFile();
    // Other platforms keep the old behaviour exactly: the ambiguity this guards against is a
    // Linux session logout, which closes every window in the session.
    final byOperator = _cmClosedByOperator || !isLinux;
    Future.wait([gFFI.serverModel.closeAll(byOperator: byOperator), gFFI.close()]).then((_) {
      if (isMacOS) {
        RdPlatformChannel.instance.terminate();
      } else {
        windowManager.setPreventClose(false);
        windowManager.close();
      }
    });
    super.onWindowClose();
  }

  void onRemoveId(String id) {
    if (tabController.state.value.tabs.isEmpty) {
      windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: gFFI.serverModel),
        ChangeNotifierProvider.value(value: gFFI.chatModel),
      ],
      child: Consumer<ServerModel>(
        builder: (context, serverModel, child) {
          final body = Scaffold(
            backgroundColor: Colors.transparent,
            body: ConnectionManager(),
          );
          if (isLinux) {
            return buildVirtualWindowFrame(context, body);
          }
          return Padding(
            padding: const EdgeInsets.all(6),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFDDE3EC), width: 1),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withOpacity(0.14),
                    blurRadius: 10,
                    spreadRadius: 0,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: body,
            ),
          );
        },
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class ConnectionManager extends StatefulWidget {
  @override
  State<StatefulWidget> createState() => ConnectionManagerState();
}

class ConnectionManagerState extends State<ConnectionManager>
    with WidgetsBindingObserver {
  final RxBool _controlPageBlock = false.obs;
  final RxBool _sidePageBlock = false.obs;
  bool _collapsed = false;
  bool _permsRowExpanded = true;
  Size _currentWindowSize = kConnectionManagerWindowSizeClosedChat;
  Timer? _headerTickTimer;
  Timer? _metricsTimer;
  int _tickCounter = 0;
  int _elapsedSeconds = 0;
  int? _trackedClientId;

  Future<void> _applyCmWindowSize(Client? activeClient,
      {bool animate = true}) async {
    final isControlled = activeClient != null &&
        activeClient.authorized &&
        !activeClient.disconnected;
    final Size targetSize;
    if (_collapsed && isControlled) {
      targetSize = kConnectionManagerWindowSizeCollapsed;
    } else if (isControlled && !_permsRowExpanded) {
      targetSize = kConnectionManagerWindowSizeWithPerms;
    } else {
      targetSize = kConnectionManagerWindowSizeClosedChat;
    }
    final prev = _currentWindowSize;
    _currentWindowSize = targetSize;
    if (isWindows) {
      if (animate) {
        await animateWindowsCmWindowBounds(prev, targetSize);
      } else {
        await setWindowsCmWindowBounds(targetSize);
      }
    } else {
      await windowManager.setSizeAlignment(targetSize, Alignment.bottomRight);
    }
  }

  void _syncActiveCmInfo(List<Client> clients) {
    final active = clients.where((c) => c.authorized && !c.disconnected).toList();
    if (active.isEmpty) {
      _clearCmActiveInfoFile();
      return;
    }
    final first = active.first;
    final payload = jsonEncode({
      'count': active.length,
      'name': first.name,
      'hostname': first.hostname,
      'peer_id': first.peerId,
    });
    _writeCmActiveInfoFile(payload);
  }

  ConnectionManagerState() {
    gFFI.serverModel.tabController.onSelected = (client_id_str) {
      final client_id = int.tryParse(client_id_str);
      if (client_id != null) {
        final client =
            gFFI.serverModel.clients.firstWhereOrNull((e) => e.id == client_id);
        if (client != null) {
          gFFI.chatModel.changeCurrentKey(MessageKey(client.peerId, client.id));
          if (client.unreadChatMessageCount.value > 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              client.unreadChatMessageCount.value = 0;
              gFFI.chatModel.showChatPage(MessageKey(client.peerId, client.id));
            });
          }
          windowManager.setTitle(getWindowNameWithId(client.peerId));
          gFFI.cmFileModel.updateCurrentClientId(client.id);
        }
      }
    };
    gFFI.chatModel.isConnManager = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      if (!allowRemoteCMModification()) {
        shouldBeBlocked(_controlPageBlock, null);
        shouldBeBlocked(_sidePageBlock, null);
      }
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!isWindows || !mounted) return;
    _metricsTimer?.cancel();
    _metricsTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final clients = gFFI.serverModel.clients;
      if (clients.isEmpty) return;
      final selectedIdx = gFFI.serverModel.tabController.state.value.selected
          .clamp(0, (clients.length - 1).clamp(0, 999));
      _applyCmWindowSize(clients[selectedIdx], animate: false);
    });
  }

  @override
  void initState() {
    gFFI.serverModel.updateClientState();
    WidgetsBinding.instance.addObserver(this);
    _headerTickTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      // Check cross-process disconnect request file from main window
      final reqFile = _cmDisconnectTriggerFile();
      if (reqFile.existsSync()) {
        try {
          reqFile.deleteSync();
        } catch (_) {}
        _clearCmActiveInfoFile();
        _cmClosedByOperator = true;
        final clientsSnapshot = List<Client>.of(gFFI.serverModel.clients);
        for (final c in clientsSnapshot) {
          bind.cmCloseConnection(connId: c.id);
        }
        gFFI.serverModel.closeAll(byOperator: true).then((_) {
          windowManager.close();
        });
        return;
      }
      _tickCounter++;
      if (_tickCounter % 4 != 0) return;
      final clients = gFFI.serverModel.clients;
      if (clients.isEmpty) return;
      final sel = gFFI.serverModel.tabController.state.value.selected
          .clamp(0, clients.length - 1);
      final c = clients[sel];
      if (_trackedClientId != c.id) {
        _trackedClientId = c.id;
        _elapsedSeconds = 0;
      }
      if (c.authorized && !c.disconnected && mounted) {
        setState(() => _elapsedSeconds++);
      }
    });
    super.initState();
  }

  @override
  void dispose() {
    _headerTickTimer?.cancel();
    _metricsTimer?.cancel();
    _clearCmActiveInfoFile();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);
    _syncActiveCmInfo(serverModel.clients);
    const bgColor = Colors.white;
    const dividerColor = Color(0xFFF1F5F9);
    const textPrimary = Color(0xFF0F172A);
    const textSecondary = Color(0xFF64748B);
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;
    final appName = bind.mainGetAppNameSync();

    pointerHandler(PointerEvent e) {
      if (serverModel.cmHiddenTimer != null) {
        serverModel.cmHiddenTimer!.cancel();
        serverModel.cmHiddenTimer = null;
        debugPrint("CM hidden timer has been canceled");
      }
    }

    if (serverModel.clients.isEmpty) {
      return Container(
        color: bgColor,
        child: Column(
          children: [
            _buildWhiteTopHeader(
              appName: appName,
              isZh: isZh,
              showCollapse: false,
              onClose: handleWindowCloseButton,
            ),
            Expanded(
              child: Center(
                child: Text(
                  translate("Waiting"),
                  style: const TextStyle(fontSize: 13, color: textSecondary),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Listener(
      onPointerDown: pointerHandler,
      onPointerMove: pointerHandler,
      child: Obx(() {
        final tabState = serverModel.tabController.state.value;
        final selectedIdx = tabState.selected
            .clamp(0, (serverModel.clients.length - 1).clamp(0, 999));
        final activeClient = serverModel.clients[selectedIdx];
        final isControlled =
            activeClient.authorized && !activeClient.disconnected;

        // State 3: Collapsed 48x48 white square icon docked at bottom-right (Sunlogin Fig 2 style)
        // Always interactive remotely so collapse/expand works even if remote config modification is off.
        if (_collapsed && isControlled) {
          final peerLabel = activeClient.name.isNotEmpty
              ? activeClient.name
              : activeClient.peerId;
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            child: Tooltip(
              key: const ValueKey('cm-collapsed-icon'),
              message: isZh
                  ? '$peerLabel 正在远程桌面（点击展开）'
                  : '$peerLabel connected (click to expand)',
              child: UuHoverBox(
                width: double.infinity,
                height: double.infinity,
                color: Colors.white,
                hoverColor: const Color(0xFFF1F5F9),
                borderRadius: 0,
                alignment: Alignment.center,
                onTap: () {
                  setState(() => _collapsed = false);
                  _applyCmWindowSize(activeClient);
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) => windowManager.startDragging(),
                  child: SizedBox.expand(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        loadIcon(21),
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            width: 7.5,
                            height: 7.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF22C55E),
                              border:
                                  Border.all(color: Colors.white, width: 1.3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // State 1 (Accept Request) / State 2 (Controlled Floating Window, Sunlogin Fig 1 in White) / State 4 (Disconnected)
        final stateKey = activeClient.disconnected
            ? 'cm-disconnected-${activeClient.id}'
            : (isControlled
                ? 'cm-controlled-${activeClient.id}'
                : 'cm-request-${activeClient.id}');

        final bodyContent = AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: _WhiteSunloginClientBody(
            key: ValueKey(stateKey),
            client: activeClient,
            isZh: isZh,
            permsExpanded: _permsRowExpanded,
            onTogglePermsExpanded: () {
              setState(() => _permsRowExpanded = !_permsRowExpanded);
              _applyCmWindowSize(activeClient);
            },
            onAccepted: () {
              setState(() {
                _collapsed = false;
                _permsRowExpanded = true;
              });
              _applyCmWindowSize(activeClient);
            },
            onCloseWindow: handleWindowCloseButton,
          ),
        );

        final mainPanel = Container(
          color: bgColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Keep top header (with 收起 button) always clickable remotely.
              _buildWhiteTopHeader(
                appName: appName,
                isZh: isZh,
                showCollapse: isControlled,
                onCollapse: () {
                  setState(() => _collapsed = true);
                  _applyCmWindowSize(activeClient);
                },
                onClose: handleWindowCloseButton,
              ),
              if (serverModel.clients.length > 1)
                Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: serverModel.clients.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final c = serverModel.clients[idx];
                      final sel = idx == selectedIdx;
                      return Center(
                        child: UuHoverBox(
                          borderRadius: 999,
                          color: sel
                              ? MyTheme.accent.withOpacity(0.12)
                              : Colors.transparent,
                          hoverColor: MyTheme.accent.withOpacity(0.08),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          onTap: () => serverModel.tabController.jumpTo(idx),
                          child: Text(
                            c.name.isNotEmpty ? c.name : c.peerId,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight:
                                  sel ? FontWeight.w600 : FontWeight.w400,
                              color: sel ? MyTheme.accent : textSecondary,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              Expanded(
                child: allowRemoteCMModification()
                    ? bodyContent
                    : buildRemoteBlock(
                        child: _buildKeyEventBlock(bodyContent),
                        block: _controlPageBlock,
                        mask: false,
                      ),
              ),
            ],
          ),
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final showSide = constraints.maxWidth >
                kConnectionManagerWindowSizeClosedChat.width + 20;
            final closedWidth = showSide
                ? kConnectionManagerWindowSizeClosedChat.width
                : constraints.maxWidth;
            final sideWidth =
                (constraints.maxWidth - closedWidth).clamp(0.0, double.infinity);

            return Container(
              color: bgColor,
              child: Row(
                children: [
                  if (showSide)
                    Consumer<ChatModel>(
                      builder: (_, model, child) => Container(
                        width: sideWidth,
                        decoration: const BoxDecoration(
                          border:
                              Border(right: BorderSide(color: dividerColor)),
                        ),
                        child: allowRemoteCMModification()
                            ? buildSidePage()
                            : buildRemoteBlock(
                                child: buildSidePage(),
                                block: _sidePageBlock,
                                mask: true,
                              ),
                      ),
                    ),
                  SizedBox(
                    width: closedWidth,
                    child: mainPanel,
                  ),
                ],
              ),
            );
          },
        );
      }),
    );
  }

  Widget _buildWhiteTopHeader({
    required String appName,
    required bool isZh,
    required bool showCollapse,
    VoidCallback? onCollapse,
    required Future<bool> Function() onClose,
  }) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => windowManager.startDragging(),
              child: Padding(
                padding: const EdgeInsets.only(left: 14),
                child: Row(
                  children: [
                    loadIcon(22),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        isZh ? '$appName 远程控制' : '$appName Remote',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (showCollapse && onCollapse != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: UuHoverBox(
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                borderRadius: 6,
                color: Colors.white,
                hoverColor: const Color(0xFFF1F5F9),
                borderColor: const Color(0xFFD5DCE6),
                hoverBorderColor: const Color(0xFF94A3B8),
                alignment: Alignment.center,
                onTap: onCollapse,
                child: Text(
                  isZh ? '收起' : 'Hide',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tooltip(
                message: translate('Close'),
                child: UuHoverBox(
                  width: 26,
                  height: 26,
                  borderRadius: 6,
                  hoverColor: const Color(0xFFEF4444).withOpacity(0.12),
                  alignment: Alignment.center,
                  onTap: () async => await onClose(),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget buildSidePage() {
    final selected = gFFI.serverModel.tabController.state.value.selected;
    if (selected < 0 || selected >= gFFI.serverModel.clients.length) {
      return Offstage();
    }
    final clientType = gFFI.serverModel.clients[selected].type_();
    if (clientType == ClientType.file) {
      return _FileTransferLogPage();
    } else {
      return ChatPage(type: ChatPageType.desktopCM);
    }
  }

  Widget _buildKeyEventBlock(Widget child) {
    return ExcludeFocus(child: child, excluding: true);
  }

  Widget buildTitleBar() {
    return SizedBox(
      height: kDesktopRemoteTabBarHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const _AppIcon(),
          Expanded(
            child: GestureDetector(
              onPanStart: (d) {
                windowManager.startDragging();
              },
              child: Container(
                color: Theme.of(context).colorScheme.background,
              ),
            ),
          ),
          const SizedBox(
            width: 4.0,
          ),
          const _CloseButton()
        ],
      ),
    );
  }

  Widget buildScrollJumper() {
    final offstage = gFFI.serverModel.clients.length < 2;
    final sc = gFFI.serverModel.tabController.state.value.scrollController;
    return Offstage(
        offstage: offstage,
        child: Row(
          children: [
            ActionIcon(
                icon: Icons.arrow_left, iconSize: 22, onTap: sc.backward),
            ActionIcon(
                icon: Icons.arrow_right, iconSize: 22, onTap: sc.forward),
          ],
        ));
  }

  Future<bool> handleWindowCloseButton() async {
    var tabController = gFFI.serverModel.tabController;
    final connLength = tabController.length;
    if (connLength <= 1) {
      _cmClosedByOperator = true;
      windowManager.close();
      return true;
    } else {
      final bool res;
      if (!option2bool(kOptionEnableConfirmClosingTabs,
          bind.mainGetLocalOption(key: kOptionEnableConfirmClosingTabs))) {
        res = true;
      } else {
        res = await closeConfirmDialog();
      }
      if (res) {
        // After the dialog, never before it: an external close while it is open must not
        // inherit an intent the user had not expressed yet.
        _cmClosedByOperator = true;
        windowManager.close();
      }
      return res;
    }
  }
}

Widget buildConnectionCard(
  Client client, {
  bool showPerms = false,
  VoidCallback? onTogglePerms,
  VoidCallback? onCollapse,
}) {
  final canShowPerms = !(client.type_() == ClientType.file ||
      client.type_() == ClientType.portForward ||
      client.type_() == ClientType.terminal ||
      client.disconnected);
  return Consumer<ServerModel>(
    builder: (context, value, child) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        key: ValueKey(client.id),
        children: [
          _CmHeader(
            client: client,
            canTogglePerms: canShowPerms && onTogglePerms != null,
            permsExpanded: showPerms,
            onTogglePerms: onTogglePerms,
          ),
          if (canShowPerms && showPerms) ...[
            const SizedBox(height: 8),
            _PrivilegeBoard(client: client),
          ],
          const Spacer(),
          _CmControlPanel(client: client),
        ],
      ),
    ),
  );
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: 4.0),
      child: loadIcon(30),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () {
        windowManager.close();
      },
      icon: const Icon(
        IconFont.close,
        size: 18,
      ),
      splashColor: Colors.transparent,
      hoverColor: Colors.transparent,
    );
  }
}

class _CmHeader extends StatefulWidget {
  final Client client;
  final bool canTogglePerms;
  final bool permsExpanded;
  final VoidCallback? onTogglePerms;

  const _CmHeader({
    Key? key,
    required this.client,
    this.canTogglePerms = false,
    this.permsExpanded = false,
    this.onTogglePerms,
  }) : super(key: key);

  @override
  State<_CmHeader> createState() => _CmHeaderState();
}

class _CmHeaderState extends State<_CmHeader>
    with AutomaticKeepAliveClientMixin {
  Client get client => widget.client;

  final _time = 0.obs;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(Duration(seconds: 1), (_) {
      if (client.authorized && !client.disconnected) {
        _time.value = _time.value + 1;
      }
    });
    // Call onSelected in post frame callback, since we cannot guarantee that the callback will not call setState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      gFFI.serverModel.tabController.onSelected?.call(client.id.toString());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg =
        isDark ? const Color(0xFF1B2130) : const Color(0xFFF8FAFC);
    final borderColor =
        isDark ? const Color(0xFF262E3E) : const Color(0xFFE8EEF5);
    final textPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    String? modeTag;
    if (client.type_() == ClientType.terminal) {
      modeTag = translate("Terminal");
    } else if (client.type_() == ClientType.file) {
      modeTag = translate("Transfer file");
    } else if (client.type_() == ClientType.camera) {
      modeTag = translate("View camera");
    } else if (client.portForward.isNotEmpty) {
      modeTag = "Port Forward: ${client.portForward}";
    }

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildClientAvatar().marginOnly(right: 12.0),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        client.name.isNotEmpty ? client.name : client.peerId,
                        style: TextStyle(
                          color: textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (modeTag != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: MyTheme.accent.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          modeTag,
                          style: const TextStyle(
                            color: MyTheme.accent,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      client.peerId,
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 12,
                        letterSpacing: 0.3,
                      ),
                    ),
                    if (client.authorized && !client.disconnected) ...[
                      const SizedBox(width: 8),
                      Obx(
                        () => Text(
                          formatDurationToTime(
                            Duration(seconds: _time.value),
                          ),
                          style: const TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (widget.canTogglePerms) ...[
            Tooltip(
              message: translate('Permissions'),
              child: UuHoverBox(
                width: 30,
                height: 30,
                borderRadius: 7,
                color: widget.permsExpanded
                    ? MyTheme.accent.withOpacity(0.14)
                    : Colors.transparent,
                hoverColor: MyTheme.accent.withOpacity(0.12),
                alignment: Alignment.center,
                onTap: widget.onTogglePerms,
                child: UuSvgIcon(
                  'sliders-horizontal',
                  size: 15,
                  color: widget.permsExpanded ? MyTheme.accent : textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Offstage(
            offstage: !client.authorized ||
                (client.type_() != ClientType.remote &&
                    client.type_() != ClientType.file &&
                    client.type_() != ClientType.camera),
            child: Tooltip(
              message: client.type_() == ClientType.file
                  ? translate('Transfer file')
                  : translate('Chat'),
              child: UuHoverBox(
                width: 30,
                height: 30,
                borderRadius: 7,
                color: MyTheme.accent.withOpacity(0.08),
                hoverColor: MyTheme.accent.withOpacity(0.16),
                alignment: Alignment.center,
                onTap: () => checkClickTime(client.id, () {
                  if (client.type_() == ClientType.file) {
                    gFFI.chatModel.toggleCMFilePage();
                  } else {
                    gFFI.chatModel
                        .toggleCMChatPage(MessageKey(client.peerId, client.id));
                  }
                }),
                child: UuSvgIcon(
                  client.type_() == ClientType.file
                      ? 'folder'
                      : 'message-square',
                  size: 15,
                  color: MyTheme.accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;

  Widget _buildClientAvatar() {
    return buildAvatarWidget(
          avatar: client.avatar,
          size: 42,
          borderRadius: 11,
          fallback: _buildInitialAvatar(),
        ) ??
        _buildInitialAvatar();
  }

  Widget _buildInitialAvatar() {
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: MyTheme.accent.withOpacity(0.12),
        borderRadius: BorderRadius.circular(11),
      ),
      child: const UuSvgIcon(
        'laptop',
        size: 20,
        color: MyTheme.accent,
      ),
    );
  }
}

class _PrivilegeBoard extends StatefulWidget {
  final Client client;

  const _PrivilegeBoard({Key? key, required this.client}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _PrivilegeBoardState();
}

class _PrivilegeBoardState extends State<_PrivilegeBoard> {
  late final client = widget.client;
  Widget buildPermissionIcon(bool enabled, IconData iconData,
      Function(bool)? onTap, String tooltipText,
      {required bool canModify, String? shortLabel}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final offBg = isDark ? const Color(0xFF1B2130) : const Color(0xFFF8FAFC);
    final offBorder =
        isDark ? const Color(0xFF262E3E) : const Color(0xFFE5EAF2);
    final offIcon = isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
    final onBg = canModify
        ? MyTheme.accent.withOpacity(0.10)
        : MyTheme.accent.withOpacity(0.06);
    final onBorder = enabled ? MyTheme.accent.withOpacity(0.32) : offBorder;

    return Tooltip(
      message: "$tooltipText: ${enabled ? "ON" : "OFF"}",
      waitDuration: const Duration(milliseconds: 250),
      child: UuHoverBox(
        borderRadius: 10,
        color: enabled ? onBg : offBg,
        hoverColor: enabled
            ? MyTheme.accent.withOpacity(0.18)
            : (isDark ? const Color(0xFF252D3F) : const Color(0xFFEEF2F6)),
        borderColor: onBorder,
        alignment: Alignment.center,
        onTap: canModify
            ? () =>
                checkClickTime(widget.client.id, () => onTap?.call(!enabled))
            : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              iconData,
              size: 18,
              color: enabled ? MyTheme.accent : offIcon,
            ),
            if (shortLabel != null) ...[
              const SizedBox(height: 4),
              Text(
                shortLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: enabled ? FontWeight.w600 : FontWeight.w400,
                  color: enabled ? MyTheme.accent : offIcon,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;
    final crossAxisCount = 4;
    final spacing = 8.0;
    final canModifyPermission =
        bind.mainGetBuildinOption(key: kOptionEnablePermChangeInAcceptWindow) !=
            'N';
    return SizedBox(
      width: double.infinity,
      height: 112.0,
      child: GridView.count(
        crossAxisCount: crossAxisCount,
        childAspectRatio: 1.45,
        padding: EdgeInsets.zero,
        mainAxisSpacing: 6.0,
        crossAxisSpacing: 6.0,
        children: client.type_() == ClientType.camera
                  ? [
                      buildPermissionIcon(
                        client.audio,
                        Icons.volume_up_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "audio",
                              enabled: enabled);
                          setState(() {
                            client.audio = enabled;
                          });
                        },
                        translate('Enable audio'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '声音' : 'Audio',
                      ),
                      buildPermissionIcon(
                        client.recording,
                        Icons.videocam_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "recording",
                              enabled: enabled);
                          setState(() {
                            client.recording = enabled;
                          });
                        },
                        translate('Enable recording session'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '录屏' : 'Record',
                      ),
                    ]
                  : [
                      buildPermissionIcon(
                        client.keyboard,
                        Icons.keyboard_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "keyboard",
                              enabled: enabled);
                          setState(() {
                            client.keyboard = enabled;
                          });
                        },
                        translate('Enable keyboard/mouse'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '键鼠' : 'Input',
                      ),
                      buildPermissionIcon(
                        client.clipboard,
                        Icons.content_paste_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "clipboard",
                              enabled: enabled);
                          setState(() {
                            client.clipboard = enabled;
                          });
                        },
                        translate('Enable clipboard'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '剪贴板' : 'Clip',
                      ),
                      buildPermissionIcon(
                        client.audio,
                        Icons.volume_up_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "audio",
                              enabled: enabled);
                          setState(() {
                            client.audio = enabled;
                          });
                        },
                        translate('Enable audio'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '声音' : 'Audio',
                      ),
                      buildPermissionIcon(
                        client.file,
                        Icons.folder_outlined,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "file",
                              enabled: enabled);
                          setState(() {
                            client.file = enabled;
                          });
                        },
                        translate('Enable file copy and paste'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '文件' : 'File',
                      ),
                      buildPermissionIcon(
                        client.restart,
                        Icons.restart_alt_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "restart",
                              enabled: enabled);
                          setState(() {
                            client.restart = enabled;
                          });
                        },
                        translate('Enable remote restart'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '重启' : 'Restart',
                      ),
                      buildPermissionIcon(
                        client.recording,
                        Icons.videocam_outlined,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "recording",
                              enabled: enabled);
                          setState(() {
                            client.recording = enabled;
                          });
                        },
                        translate('Enable recording session'),
                        canModify: canModifyPermission,
                        shortLabel: isZh ? '录屏' : 'Record',
                      ),
                      // only windows support block input
                      if (isWindows)
                        buildPermissionIcon(
                          client.blockInput,
                          Icons.block_rounded,
                          (enabled) {
                            bind.cmSwitchPermission(
                                connId: client.id,
                                name: "block_input",
                                enabled: enabled);
                            setState(() {
                              client.blockInput = enabled;
                            });
                          },
                          translate('Enable blocking user input'),
                          canModify: canModifyPermission,
                          shortLabel: isZh ? '锁输入' : 'Lock',
                        ),
                      if (bind.mainSupportedPrivacyModeImpls() != '[]')
                        buildPermissionIcon(
                          client.privacyMode,
                          Icons.visibility_off_outlined,
                          (enabled) {
                            bind.cmSwitchPermission(
                                connId: client.id,
                                name: "privacy_mode",
                                enabled: enabled);
                            setState(() {
                              client.privacyMode = enabled;
                            });
                          },
                          translate('Enable privacy mode'),
                          canModify: canModifyPermission,
                          shortLabel: isZh ? '隐私' : 'Privacy',
                        )
                    ],
      ),
    );
  }
}

const double buttonBottomMargin = 8;

class _CmControlPanel extends StatelessWidget {
  final Client client;

  const _CmControlPanel({Key? key, required this.client}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return client.authorized
        ? client.disconnected
            ? buildDisconnected(context)
            : buildAuthorized(context)
        : buildUnAuthorized(context);
  }

  buildAuthorized(BuildContext context) {
    final bool canElevate = bind.cmCanElevate();
    final model = Provider.of<ServerModel>(context);
    final showElevation = canElevate &&
        model.showElevation &&
        client.type_() == ClientType.remote;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Offstage(
          offstage: !client.inVoiceCall,
          child: Row(
            children: [
              Expanded(
                child: buildButton(context,
                    color: MyTheme.accent,
                    onClick: null, onTapDown: (details) async {
                  final devicesInfo =
                      await AudioInput.getDevicesInfo(true, true);
                  List<String> devices = devicesInfo['devices'] as List<String>;
                  if (devices.isEmpty) {
                    msgBox(
                      gFFI.sessionId,
                      'custom-nocancel-info',
                      'Prompt',
                      'no_audio_input_device_tip',
                      '',
                      gFFI.dialogManager,
                    );
                    return;
                  }

                  String currentDevice = devicesInfo['current'] as String;
                  final x = details.globalPosition.dx;
                  final y = details.globalPosition.dy;
                  final position = RelativeRect.fromLTRB(x, y, x, y);
                  showMenu(
                    context: context,
                    position: position,
                    items: devices
                        .map((d) => PopupMenuItem<String>(
                              value: d,
                              height: 18,
                              padding: EdgeInsets.zero,
                              onTap: () => AudioInput.setDevice(d, true, true),
                              child: IgnorePointer(
                                  child: RadioMenuButton(
                                value: d,
                                groupValue: currentDevice,
                                onChanged: (v) {
                                  if (v != null)
                                    AudioInput.setDevice(v, true, true);
                                },
                                child: Container(
                                  child: Text(
                                    d,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                  constraints: BoxConstraints(
                                      maxWidth:
                                          kConnectionManagerWindowSizeClosedChat
                                                  .width -
                                              80),
                                ),
                              )),
                            ))
                        .toList(),
                  );
                },
                    icon: Icon(
                      Icons.call_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    text: "Audio input",
                    textColor: Colors.white),
              ),
              Expanded(
                child: buildButton(
                  context,
                  color: Colors.red,
                  onClick: () => closeVoiceCall(),
                  icon: Icon(
                    Icons.call_end_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  text: "Stop voice call",
                  textColor: Colors.white,
                ),
              )
            ],
          ),
        ),
        Offstage(
          offstage: !client.incomingVoiceCall,
          child: Row(
            children: [
              Expanded(
                child: buildButton(context,
                    color: MyTheme.accent,
                    onClick: () => handleVoiceCall(true),
                    icon: Icon(
                      Icons.call_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    text: "Accept",
                    textColor: Colors.white),
              ),
              Expanded(
                child: buildButton(
                  context,
                  color: Colors.red,
                  onClick: () => handleVoiceCall(false),
                  icon: Icon(
                    Icons.phone_disabled_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  text: "Dismiss",
                  textColor: Colors.white,
                ),
              )
            ],
          ),
        ),
        Offstage(
          offstage: !client.fromSwitch,
          child: buildButton(context,
              color: Colors.purple,
              onClick: () => handleSwitchBack(context),
              icon: Icon(Icons.reply, color: Colors.white),
              text: "Switch Sides",
              textColor: Colors.white),
        ),
        Offstage(
          offstage: !showElevation,
          child: buildButton(
            context,
            color: MyTheme.accent,
            onClick: () {
              handleElevate(context);
              windowManager.minimize();
            },
            icon: Icon(
              Icons.security_rounded,
              color: Colors.white,
              size: 14,
            ),
            text: 'Elevate',
            textColor: Colors.white,
          ),
        ),
        Row(
          children: [
            Expanded(
              child: buildButton(context,
                  color: Colors.redAccent,
                  onClick: handleDisconnect,
                  text: 'Disconnect',
                  icon: Icon(
                    Icons.link_off_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  textColor: Colors.white),
            ),
          ],
        )
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  buildDisconnected(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(
            child: buildButton(context,
                color: MyTheme.accent,
                onClick: handleClose,
                text: 'Close',
                textColor: Colors.white)),
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  buildUnAuthorized(BuildContext context) {
    final bool canElevate = bind.cmCanElevate();
    final model = Provider.of<ServerModel>(context);
    final showElevation = canElevate &&
        model.showElevation &&
        client.type_() == ClientType.remote &&
        bind.mainGetBuildinOption(
                key: kOptionHideElevateButtonInAcceptWindow) !=
            'Y';
    final showAccept = model.approveMode != 'password';
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Offstage(
          offstage: !showElevation || !showAccept,
          child: buildButton(context, color: Colors.green[700], onClick: () {
            handleAccept(context);
            handleElevate(context);
            windowManager.minimize();
          },
              text: 'Accept and Elevate',
              icon: Icon(
                Icons.security_rounded,
                color: Colors.white,
                size: 14,
              ),
              textColor: Colors.white,
              tooltip: 'accept_and_elevate_btn_tooltip'),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              flex: 1,
              child: buildButton(
                context,
                color: Colors.transparent,
                border: Border.all(color: Colors.grey),
                onClick: handleDisconnect,
                text: 'Cancel',
                textColor: null,
              ),
            ),
            if (showAccept) ...[
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: buildButton(
                  context,
                  color: MyTheme.accent,
                  onClick: () {
                    handleAccept(context);
                    windowManager.minimize();
                  },
                  text: 'Accept',
                  textColor: Colors.white,
                ),
              ),
            ],
          ],
        ),
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  Widget buildButton(BuildContext context,
      {required Color? color,
      GestureTapCallback? onClick,
      Widget? icon,
      BoxBorder? border,
      required String text,
      required Color? textColor,
      String? tooltip,
      GestureTapDownCallback? onTapDown}) {
    assert(!(onClick == null && onTapDown == null));
    Widget textWidget;
    if (icon != null) {
      textWidget = Text(
        translate(text),
        style: TextStyle(color: textColor),
        textAlign: TextAlign.center,
      );
    } else {
      textWidget = Expanded(
        child: Text(
          translate(text),
          style: TextStyle(color: textColor),
          textAlign: TextAlign.center,
        ),
      );
    }
    final borderRadius = BorderRadius.circular(10.0);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDisconnect = color == Colors.redAccent;
    final effectiveColor = isDisconnect
        ? const Color(0xFFEF4444).withOpacity(isDark ? 0.16 : 0.10)
        : (color == Colors.green[700] ? const Color(0xFF10B981) : color);
    final effectiveTextColor =
        isDisconnect ? const Color(0xFFEF4444) : textColor;
    final effectiveBorder = isDisconnect
        ? Border.all(color: const Color(0xFFEF4444).withOpacity(0.35))
        : (border != null
            ? Border.all(
                color:
                    isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))
            : null);
    final btn = Container(
      height: 36,
      decoration: BoxDecoration(
        color: effectiveColor,
        borderRadius: borderRadius,
        border: effectiveBorder,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: borderRadius,
          onTap: () {
            if (onClick == null) return;
            checkClickTime(client.id, onClick);
          },
          onTapDown: (details) {
            if (onTapDown == null) return;
            checkClickTime(client.id, () {
              onTapDown.call(details);
            });
          },
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null)
                IconTheme.merge(
                  data: IconThemeData(color: effectiveTextColor),
                  child: icon,
                ).marginOnly(right: 6),
              DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: effectiveTextColor,
                ),
                child: textWidget,
              ),
            ],
          ),
        ),
      ),
    );
    return (tooltip != null
            ? Tooltip(
                message: translate(tooltip),
                child: btn,
              )
            : btn)
        .marginAll(4);
  }

  void handleDisconnect() {
    bind.cmCloseConnection(connId: client.id);
  }

  void handleAccept(BuildContext context) {
    final model = Provider.of<ServerModel>(context, listen: false);
    model.sendLoginResponse(client, true);
  }

  void handleElevate(BuildContext context) {
    final model = Provider.of<ServerModel>(context, listen: false);
    model.setShowElevation(false);
    bind.cmElevatePortable(connId: client.id);
  }

  void handleClose() async {
    await bind.cmRemoveDisconnectedConnection(connId: client.id);
    if (await bind.cmGetClientsLength() == 0) {
      windowManager.close();
    }
  }

  void handleSwitchBack(BuildContext context) {
    bind.cmSwitchBack(connId: client.id);
  }

  void handleVoiceCall(bool accept) {
    bind.cmHandleIncomingVoiceCall(id: client.id, accept: accept);
  }

  void closeVoiceCall() {
    bind.cmCloseVoiceCall(id: client.id);
  }
}

void checkClickTime(int id, Function() callback) async {
  if (allowRemoteCMModification()) {
    callback();
    return;
  }
  var clickCallbackTime = DateTime.now().millisecondsSinceEpoch;
  await bind.cmCheckClickTime(connId: id);
  Timer(const Duration(milliseconds: 120), () async {
    var d = clickCallbackTime - await bind.cmGetClickTime();
    if (d > 120) callback();
  });
}

bool allowRemoteCMModification() {
  return option2bool(kOptionAllowRemoteCmModification,
      bind.mainGetLocalOption(key: kOptionAllowRemoteCmModification));
}

class _FileTransferLogPage extends StatefulWidget {
  _FileTransferLogPage({Key? key}) : super(key: key);

  @override
  State<_FileTransferLogPage> createState() => __FileTransferLogPageState();
}

class __FileTransferLogPageState extends State<_FileTransferLogPage> {
  @override
  Widget build(BuildContext context) {
    return statusList();
  }

  Widget generateCard(Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.all(
          Radius.circular(15.0),
        ),
      ),
      child: child,
    );
  }

  iconLabel(CmFileLog item) {
    switch (item.action) {
      case CmFileAction.none:
        return Container();
      case CmFileAction.localToRemote:
      case CmFileAction.remoteToLocal:
        return Column(
          children: [
            Transform.rotate(
              angle: item.action == CmFileAction.remoteToLocal ? 0 : pi,
              child: SvgPicture.asset(
                "assets/arrow.svg",
                colorFilter: svgColor(Theme.of(context).tabBarTheme.labelColor),
              ),
            ),
            Text(item.action == CmFileAction.remoteToLocal
                ? translate('Send')
                : translate('Receive'))
          ],
        );
      case CmFileAction.remove:
        return Column(
          children: [
            Icon(
              Icons.delete,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Delete'))
          ],
        );
      case CmFileAction.createDir:
        return Column(
          children: [
            Icon(
              Icons.create_new_folder,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Create Folder'))
          ],
        );
      case CmFileAction.rename:
        return Column(
          children: [
            Icon(
              Icons.drive_file_move_outlined,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Rename'))
          ],
        );
    }
  }

  Widget statusList() {
    return PreferredSize(
      preferredSize: const Size(200, double.infinity),
      child: Container(
          padding: const EdgeInsets.all(12.0),
          child: Obx(
            () {
              final jobTable = gFFI.cmFileModel.currentJobTable;
              statusListView(List<CmFileLog> jobs) => ListView.builder(
                    controller: ScrollController(),
                    itemBuilder: (BuildContext context, int index) {
                      final item = jobs[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: generateCard(
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 50,
                                    child: iconLabel(item),
                                  ).paddingOnly(left: 15),
                                  const SizedBox(
                                    width: 16.0,
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.fileName,
                                        ).paddingSymmetric(vertical: 10),
                                        if (item.totalSize > 0)
                                          Text(
                                            '${translate("Total")} ${readableFileSize(item.totalSize.toDouble())}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: MyTheme.darkGray,
                                            ),
                                          ),
                                        if (item.totalSize > 0)
                                          Offstage(
                                            offstage: item.state !=
                                                JobState.inProgress,
                                            child: Text(
                                              '${translate("Speed")} ${readableFileSize(item.speed)}/s',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: MyTheme.darkGray,
                                              ),
                                            ),
                                          ),
                                        Offstage(
                                          offstage: !(item.isTransfer() &&
                                              item.state !=
                                                  JobState.inProgress),
                                          child: Text(
                                            translate(
                                              item.display(),
                                            ),
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: MyTheme.darkGray,
                                            ),
                                          ),
                                        ),
                                        if (item.totalSize > 0)
                                          Offstage(
                                            offstage: item.state !=
                                                JobState.inProgress,
                                            child: LinearPercentIndicator(
                                              padding:
                                                  EdgeInsets.only(right: 15),
                                              animateFromLastPercent: true,
                                              center: Text(
                                                '${(item.finishedSize / item.totalSize * 100).toStringAsFixed(0)}%',
                                              ),
                                              barRadius: Radius.circular(15),
                                              percent: item.finishedSize /
                                                  item.totalSize,
                                              progressColor: MyTheme.accent,
                                              backgroundColor:
                                                  Theme.of(context).hoverColor,
                                              lineHeight:
                                                  kDesktopFileTransferRowHeight,
                                            ).paddingSymmetric(vertical: 15),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [],
                                  ),
                                ],
                              ),
                            ],
                          ).paddingSymmetric(vertical: 10),
                        ),
                      );
                    },
                    itemCount: jobTable.length,
                  );

              return jobTable.isEmpty
                  ? generateCard(
                      Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SvgPicture.asset(
                              "assets/transfer.svg",
                              colorFilter: svgColor(
                                  Theme.of(context).tabBarTheme.labelColor),
                              height: 40,
                            ).paddingOnly(bottom: 10),
                            Text(
                              translate("No transfers in progress"),
                              textAlign: TextAlign.center,
                              textScaler: TextScaler.linear(1.20),
                              style: TextStyle(
                                  color:
                                      Theme.of(context).tabBarTheme.labelColor),
                            ),
                          ],
                        ),
                      ),
                    )
                  : statusListView(jobTable);
            },
          )),
    );
  }
}


class _WhiteSunloginClientBody extends StatefulWidget {
  final Client client;
  final bool isZh;
  final bool permsExpanded;
  final VoidCallback onTogglePermsExpanded;
  final VoidCallback onAccepted;
  final Future<bool> Function() onCloseWindow;

  const _WhiteSunloginClientBody({
    Key? key,
    required this.client,
    required this.isZh,
    required this.permsExpanded,
    required this.onTogglePermsExpanded,
    required this.onAccepted,
    required this.onCloseWindow,
  }) : super(key: key);

  @override
  State<_WhiteSunloginClientBody> createState() =>
      _WhiteSunloginClientBodyState();
}

class _WhiteSunloginClientBodyState extends State<_WhiteSunloginClientBody> {
  Client get client => widget.client;

  String get _peerShortLabel {
    final name = client.name.trim();
    if (name.isNotEmpty) return name;
    final id = client.peerId.trim();
    if (id.length > 9) {
      return '${id.substring(0, 3)}...${id.substring(id.length - 4)}';
    }
    return id;
  }

  String get _sessionTypeText {
    switch (client.type_()) {
      case ClientType.file:
        return widget.isZh ? '正在文件传输' : 'file transfer';
      case ClientType.terminal:
        return widget.isZh ? '正在终端会话' : 'terminal session';
      case ClientType.camera:
        return widget.isZh ? '正在查看摄像头' : 'viewing camera';
      case ClientType.portForward:
        return widget.isZh ? '正在端口映射' : 'port forwarding';
      default:
        return widget.isZh ? '正在远程桌面' : 'controlling desktop';
    }
  }

  void _accept({bool elevate = false}) {
    checkClickTime(client.id, () {
      client.authorized = true;
      gFFI.serverModel.sendLoginResponse(client, true);
      if (elevate) {
        bind.cmElevatePortable(connId: client.id);
      }
      widget.onAccepted();
    });
  }

  void _disconnect() {
    checkClickTime(client.id, () {
      bind.cmCloseConnection(connId: client.id);
      gFFI.serverModel.tabController.closeBy(client.id.toString());
    });
  }

  void _togglePerm(String name, bool nextVal, VoidCallback apply) {
    final canModify =
        bind.mainGetBuildinOption(key: kOptionEnablePermChangeInAcceptWindow) !=
            'N';
    if (!canModify) return;
    checkClickTime(client.id, () {
      bind.cmSwitchPermission(
          connId: client.id, name: name, enabled: nextVal);
      setState(apply);
    });
  }

  @override
  Widget build(BuildContext context) {
    final model = Provider.of<ServerModel>(context);
    final isZh = widget.isZh;

    // Disconnected state
    if (client.disconnected) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 16, color: Color(0xFF94A3B8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isZh
                        ? '$_peerShortLabel 已断开连接'
                        : '$_peerShortLabel disconnected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: UuHoverBox(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                borderRadius: 7,
                color: MyTheme.accent,
                hoverColor: const Color(0xFF1D4ED8),
                alignment: Alignment.center,
                onTap: () =>
                    gFFI.serverModel.tabController.closeBy(client.id.toString()),
                child: Text(
                  translate('Close'),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // State 1: Incoming Request (White Accept Floating Card)
    if (!client.authorized) {
      final bool canElevate = bind.cmCanElevate();
      final showElevation = canElevate &&
          model.showElevation &&
          client.type_() == ClientType.remote &&
          bind.mainGetBuildinOption(
                  key: kOptionHideElevateButtonInAcceptWindow) !=
              'Y';
      final showAccept = model.approveMode != 'password';

      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.window_rounded,
                  size: 16,
                  color: Color(0xFF2563EB),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isZh
                        ? '$_peerShortLabel 请求远程协助'
                        : '$_peerShortLabel requests access',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                if (showElevation && showAccept)
                  UuHoverBox(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    borderRadius: 7,
                    color: const Color(0xFF10B981).withOpacity(0.10),
                    hoverColor: const Color(0xFF10B981).withOpacity(0.18),
                    alignment: Alignment.center,
                    onTap: () => _accept(elevate: true),
                    child: Text(
                      isZh ? '管理员接受' : 'Elevate',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF059669),
                      ),
                    ),
                  ),
                const Spacer(),
                UuHoverBox(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  borderRadius: 7,
                  color: Colors.white,
                  hoverColor: const Color(0xFFF1F5F9),
                  borderColor: const Color(0xFFD5DCE6),
                  alignment: Alignment.center,
                  onTap: _disconnect,
                  child: Text(
                    isZh ? '拒绝' : translate('Cancel'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
                if (showAccept) ...[
                  const SizedBox(width: 8),
                  UuHoverBox(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    borderRadius: 7,
                    color: MyTheme.accent,
                    hoverColor: const Color(0xFF1D4ED8),
                    alignment: Alignment.center,
                    onTap: () => _accept(),
                    child: Text(
                      isZh ? '接受' : translate('Accept'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    // State 2: Active Controlled Floating Window (White Sunlogin Fig 1 Style)
    final canChatOrFile = client.type_() == ClientType.remote ||
        client.type_() == ClientType.file ||
        client.type_() == ClientType.camera;
    final hasPermsRow = client.type_() == ClientType.remote;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Main active status row
          SizedBox(
            height: 36,
            child: Row(
              children: [
                if (hasPermsRow)
                  UuHoverBox(
                    width: 22,
                    height: 22,
                    borderRadius: 5,
                    alignment: Alignment.center,
                    onTap: widget.onTogglePermsExpanded,
                    child: Icon(
                      widget.permsExpanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_right_rounded,
                      size: 16,
                      color: const Color(0xFF64748B),
                    ),
                  )
                else
                  const SizedBox(width: 4),
                const SizedBox(width: 4),
                const Icon(
                  Icons.window_rounded,
                  size: 15.5,
                  color: Color(0xFF22C55E),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '$_peerShortLabel $_sessionTypeText',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: client.audio
                      ? (isZh ? '静音' : 'Mute audio')
                      : (isZh ? '开启声音' : 'Enable audio'),
                  child: UuHoverBox(
                    width: 28,
                    height: 28,
                    borderRadius: 6,
                    alignment: Alignment.center,
                    onTap: () => _togglePerm(
                      'audio',
                      !client.audio,
                      () => client.audio = !client.audio,
                    ),
                    child: UuSvgIcon(
                      client.audio ? 'volume-2' : 'volume-x',
                      size: 15.5,
                      color: client.audio
                          ? const Color(0xFF475569)
                          : const Color(0xFF94A3B8),
                    ),
                  ),
                ),
                if (canChatOrFile)
                  Tooltip(
                    message: client.type_() == ClientType.file
                        ? translate('Transfer file')
                        : translate('Chat'),
                    child: UuHoverBox(
                      width: 28,
                      height: 28,
                      borderRadius: 6,
                      alignment: Alignment.center,
                      onTap: () => checkClickTime(client.id, () {
                        if (client.type_() == ClientType.file) {
                          gFFI.chatModel.toggleCMFilePage();
                        } else {
                          gFFI.chatModel.toggleCMChatPage(
                              MessageKey(client.peerId, client.id));
                        }
                      }),
                      child: UuSvgIcon(
                        client.type_() == ClientType.file
                            ? 'folder'
                            : 'message-square',
                        size: 15.5,
                        color: const Color(0xFF475569),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                Tooltip(
                  message: isZh ? '断开连接' : translate('Disconnect'),
                  child: UuHoverBox(
                    width: 22,
                    height: 22,
                    borderRadius: 11,
                    color: const Color(0xFFEF4444),
                    hoverColor: const Color(0xFFDC2626),
                    alignment: Alignment.center,
                    onTap: _disconnect,
                    child: const Icon(
                      Icons.close_rounded,
                      size: 13.5,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Inline permissions checkbox row (Sunlogin Fig 1 style)
          if (hasPermsRow && widget.permsExpanded) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Row(
                children: [
                  _InlinePermCheckbox(
                    label: isZh ? '操作键鼠' : 'Input',
                    checked: client.keyboard,
                    onTap: () => _togglePerm(
                      'keyboard',
                      !client.keyboard,
                      () => client.keyboard = !client.keyboard,
                    ),
                  ),
                  const SizedBox(width: 14),
                  _InlinePermCheckbox(
                    label: isZh ? '同步剪贴板' : 'Clipboard',
                    checked: client.clipboard,
                    onTap: () => _togglePerm(
                      'clipboard',
                      !client.clipboard,
                      () => client.clipboard = !client.clipboard,
                    ),
                  ),
                  const SizedBox(width: 14),
                  _InlinePermCheckbox(
                    label: isZh ? '文件传输' : 'File',
                    checked: client.file,
                    onTap: () => _togglePerm(
                      'file',
                      !client.file,
                      () => client.file = !client.file,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InlinePermCheckbox extends StatefulWidget {
  final String label;
  final bool checked;
  final VoidCallback onTap;

  const _InlinePermCheckbox({
    required this.label,
    required this.checked,
    required this.onTap,
  });

  @override
  State<_InlinePermCheckbox> createState() => _InlinePermCheckboxState();
}

class _InlinePermCheckboxState extends State<_InlinePermCheckbox> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 15,
                height: 15,
                decoration: BoxDecoration(
                  color: widget.checked
                      ? MyTheme.accent
                      : (_hovered ? const Color(0xFFF1F5F9) : Colors.white),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: widget.checked
                        ? MyTheme.accent
                        : (_hovered
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFFCBD5E1)),
                    width: 1.3,
                  ),
                ),
                alignment: Alignment.center,
                child: widget.checked
                    ? const Icon(
                        Icons.check_rounded,
                        size: 11.5,
                        color: Colors.white,
                      )
                    : null,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: widget.checked
                      ? const Color(0xFF1E293B)
                      : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


Directory _cmIpcDir() {
  final base = Platform.environment['LOCALAPPDATA'];
  final dir = (base != null && base.isNotEmpty)
      ? Directory('$base\\RustDesk')
      : Directory.systemTemp;
  if (!dir.existsSync()) {
    try {
      dir.createSync(recursive: true);
    } catch (_) {}
  }
  return dir;
}

File _cmDisconnectTriggerFile() =>
    File('${_cmIpcDir().path}${Platform.pathSeparator}cm_disconnect.req');

File _cmActiveInfoFile() =>
    File('${_cmIpcDir().path}${Platform.pathSeparator}cm_active_info.json');

void _writeCmActiveInfoFile(String payload) {
  try {
    _cmActiveInfoFile().writeAsStringSync(payload, flush: true);
  } catch (_) {}
}

void _clearCmActiveInfoFile() {
  try {
    final f = _cmActiveInfoFile();
    if (f.existsSync()) f.deleteSync();
  } catch (_) {}
}
