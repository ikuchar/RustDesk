import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/remote_toolbar.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';

class UuRemoteToolbar extends StatefulWidget {
  final String id;
  final FFI ffi;
  final ToolbarState state;
  final DesktopTabController? tabController;
  final Function(int, Function(bool)) onEnterOrLeaveImageSetter;
  final Function(int) onEnterOrLeaveImageCleaner;
  final Function(VoidCallback) setRemoteState;

  const UuRemoteToolbar({
    Key? key,
    required this.id,
    required this.ffi,
    required this.state,
    this.tabController,
    required this.onEnterOrLeaveImageSetter,
    required this.onEnterOrLeaveImageCleaner,
    required this.setRemoteState,
  }) : super(key: key);

  @override
  State<UuRemoteToolbar> createState() => _UuRemoteToolbarState();
}

enum _UuSubmenu {
  none,
  display,
  keyboard,
  interact,
  security,
  more,
}

class _UuRemoteToolbarState extends State<UuRemoteToolbar> {
  double _fraction = 0.5;
  bool _menuOpen = false;
  _UuSubmenu _activeSubmenu = _UuSubmenu.none;
  bool _hoveredPill = false;

  // Cached async menu data loaded when opening menu
  List<TRadioMenu<String>> _viewStyles = const [];
  List<TRadioMenu<String>> _qualities = const [];
  List<TRadioMenu<String>> _codecs = const [];
  List<TToggleMenu> _cursorToggles = const [];
  List<TToggleMenu> _displayToggles = const [];
  List<TToggleMenu> _keyboardToggles = const [];
  List<TToggleMenu> _privacyToggles = const [];
  List<TTextMenu> _controlItems = const [];

  bool get _isZh {
    final lang = bind.mainGetLocalOption(key: 'lang').toLowerCase();
    return lang.isEmpty || lang.startsWith('zh');
  }

  String _l(String zh, String en) => _isZh ? zh : en;

  @override
  void initState() {
    super.initState();
    widget.onEnterOrLeaveImageSetter(hashCode, (enter) {
      // Keep menu open while gliding between capsule, primary menu, and submenu.
      // Clicking outside closes the menu via the full-screen backdrop.
    });
  }

  @override
  void dispose() {
    widget.onEnterOrLeaveImageCleaner(hashCode);
    super.dispose();
  }

  void _closeMenu() {
    if (!_menuOpen) return;
    setState(() {
      _menuOpen = false;
      _activeSubmenu = _UuSubmenu.none;
    });
  }

  Future<void> _toggleMenu() async {
    if (_menuOpen) {
      _closeMenu();
      return;
    }
    await _loadMenuData();
    if (!mounted) return;
    setState(() {
      _menuOpen = true;
      _activeSubmenu = _UuSubmenu.none;
    });
  }

  Future<void> _loadMenuData() async {
    try {
      final results = await Future.wait([
        toolbarViewStyle(context, widget.id, widget.ffi),
        toolbarImageQuality(context, widget.id, widget.ffi),
        toolbarCodec(context, widget.id, widget.ffi),
        toolbarCursor(context, widget.id, widget.ffi),
        toolbarDisplayToggle(context, widget.id, widget.ffi),
      ]);
      if (!mounted) return;
      _viewStyles = results[0] as List<TRadioMenu<String>>;
      _qualities = results[1] as List<TRadioMenu<String>>;
      _codecs = results[2] as List<TRadioMenu<String>>;
      _cursorToggles = results[3] as List<TToggleMenu>;
      _displayToggles = results[4] as List<TToggleMenu>;
      _keyboardToggles = toolbarKeyboardToggles(widget.ffi);
      final privacyState = PrivacyModeState.find(widget.id);
      _privacyToggles =
          toolbarPrivacyMode(privacyState, context, widget.id, widget.ffi);
      _controlItems = toolbarControls(context, widget.id, widget.ffi);
    } catch (e) {
      debugPrint('UuRemoteToolbar _loadMenuData error: $e');
    }
  }

  Future<void> _refreshMenuData() async {
    await _loadMenuData();
    if (mounted) setState(() {});
  }

  void _toggleFullscreen() {
    stateGlobal.setFullscreen(!stateGlobal.fullscreen.value);
  }

  Future<void> _closeSession() async {
    _closeMenu();
    if (widget.tabController != null) {
      if (await desktopTryShowTabAuditDialogCloseCancelled(
        id: widget.id,
        tabController: widget.tabController!,
      )) {
        return;
      }
      widget.tabController!.closeBy(widget.id);
    } else {
      await widget.ffi.close();
    }
  }

  void _onHoverChange(bool hovered) {
    _hoveredPill = hovered;
    if (hovered) {
      widget.ffi.inputModel.enterOrLeave(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        const pillWidth = 114.0;
        const pillHeight = 34.0;
        const menuWidth = 192.0;
        const submenuWidth = 228.0;

        final usableW = (maxW - pillWidth - 16).clamp(0.0, double.infinity);
        final pillLeft = 8.0 + usableW * _fraction;
        const pillTop = 10.0;

        final menuLeft =
            (pillLeft + pillWidth / 2 - menuWidth / 2).clamp(8.0, (maxW - menuWidth - 8).clamp(8.0, double.infinity));
        const menuBridgeGap = 8.0;
        const menuAnchorTop = pillTop + pillHeight;
        const menuTop = menuAnchorTop + menuBridgeGap;
        const submenuBridgeGap = 6.0;

        final showSubmenuOnLeft =
            menuLeft + menuWidth + submenuBridgeGap + submenuWidth > maxW - 8;
        final submenuAnchorLeft = showSubmenuOnLeft
            ? (menuLeft - submenuWidth - submenuBridgeGap)
                .clamp(8.0, double.infinity)
            : (menuLeft + menuWidth);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (_menuOpen)
              Positioned.fill(
                child: MouseRegion(
                  onEnter: (_) => widget.ffi.inputModel.enterOrLeave(false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _closeMenu,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            // Floating Capsule Pill
            Positioned(
              left: pillLeft,
              top: pillTop,
              child: MouseRegion(
                onEnter: (_) => _onHoverChange(true),
                onExit: (_) => _onHoverChange(false),
                child: GestureDetector(
                  onHorizontalDragUpdate: (details) {
                    if (usableW <= 0) return;
                    setState(() {
                      _fraction =
                          (_fraction + details.delta.dx / usableW).clamp(0.0, 1.0);
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: pillWidth,
                    height: pillHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: _hoveredPill || _menuOpen
                          ? const Color(0xF0252830)
                          : const Color(0xCC22252C),
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(
                        color: Colors.white
                            .withOpacity(_menuOpen ? 0.32 : 0.20),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.35),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _CapsuleIconButton(
                          svg: 'menu',
                          tooltip: _menuOpen ? '' : _l('远程菜单', 'Menu'),
                          active: _menuOpen,
                          onTap: _toggleMenu,
                        ),
                        Container(
                          width: 1,
                          height: 14,
                          color: Colors.white.withOpacity(0.20),
                        ),
                        Obx(() {
                          final fs = stateGlobal.fullscreen.value;
                          return _CapsuleIconButton(
                            svg: fs ? 'minimize' : 'maximize',
                            tooltip: fs
                                ? _l('退出全屏', 'Exit Fullscreen')
                                : _l('全屏显示', 'Fullscreen'),
                            onTap: _toggleFullscreen,
                          );
                        }),
                        _CapsuleIconButton(
                          svg: 'camera',
                          tooltip: _l('截屏', 'Screenshot'),
                          onTap: () async {
                            _closeMenu();
                            final pi = widget.ffi.ffiModel.pi;
                            if (pi.currentDisplay == kAllDisplayValue) {
                              showToast(translate(
                                  'screenshot-merged-screen-not-supported-tip'));
                              return;
                            }
                            await bind.sessionTakeScreenshot(
                                sessionId: widget.ffi.sessionId,
                                display: pi.currentDisplay);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Primary Dropdown Menu (with transparent top safe-zone bridge from capsule)
            if (_menuOpen)
              Positioned(
                left: menuLeft,
                top: menuAnchorTop,
                child: MouseRegion(
                  onEnter: (_) => _onHoverChange(true),
                  child: Padding(
                    padding: const EdgeInsets.only(top: menuBridgeGap),
                    child: Container(
                      width: menuWidth,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xF51F2126),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.12),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.45),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MenuRow(
                            svg: 'monitor',
                            label: _l('桌面设置', 'Display'),
                            hasSubmenu: true,
                            selected: _activeSubmenu == _UuSubmenu.display,
                            onHover: () => setState(
                                () => _activeSubmenu = _UuSubmenu.display),
                            onTap: () => setState(
                                () => _activeSubmenu = _UuSubmenu.display),
                          ),
                          _MenuRow(
                            svg: 'keyboard',
                            label: _l('键鼠和快捷', 'Input & Keys'),
                            hasSubmenu: true,
                            selected: _activeSubmenu == _UuSubmenu.keyboard,
                            onHover: () => setState(
                                () => _activeSubmenu = _UuSubmenu.keyboard),
                            onTap: () => setState(
                                () => _activeSubmenu = _UuSubmenu.keyboard),
                          ),
                          _MenuRow(
                            svg: 'folder-sync',
                            label: _l('远程文件', 'File Transfer'),
                            onHover: () =>
                                setState(() => _activeSubmenu = _UuSubmenu.none),
                            onTap: () {
                              _closeMenu();
                              connect(context, widget.id, isFileTransfer: true);
                            },
                          ),
                          _MenuRow(
                            svg: 'message-square',
                            label: _l('互动', 'Interact'),
                            hasSubmenu: true,
                            selected: _activeSubmenu == _UuSubmenu.interact,
                            onHover: () => setState(
                                () => _activeSubmenu = _UuSubmenu.interact),
                            onTap: () => setState(
                                () => _activeSubmenu = _UuSubmenu.interact),
                          ),
                          _MenuRow(
                            svg: 'shield',
                            label: _l('安全', 'Security'),
                            hasSubmenu: true,
                            selected: _activeSubmenu == _UuSubmenu.security,
                            onHover: () => setState(
                                () => _activeSubmenu = _UuSubmenu.security),
                            onTap: () => setState(
                                () => _activeSubmenu = _UuSubmenu.security),
                          ),
                          _MenuRow(
                            svg: 'ellipsis',
                            label: _l('更多', 'More'),
                            hasSubmenu: true,
                            selected: _activeSubmenu == _UuSubmenu.more,
                            onHover: () =>
                                setState(() => _activeSubmenu = _UuSubmenu.more),
                            onTap: () =>
                                setState(() => _activeSubmenu = _UuSubmenu.more),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            child: Container(
                              height: 1,
                              color: Colors.white.withOpacity(0.08),
                            ),
                          ),
                          _MenuRow(
                            svg: 'circle-x',
                            label: _l('结束远控', 'Disconnect'),
                            danger: true,
                            onHover: () =>
                                setState(() => _activeSubmenu = _UuSubmenu.none),
                            onTap: _closeSession,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // Secondary Submenu (with horizontal safe-zone bridge from primary menu)
            if (_menuOpen && _activeSubmenu != _UuSubmenu.none)
              Positioned(
                left: submenuAnchorLeft,
                top: menuTop,
                child: MouseRegion(
                  onEnter: (_) => _onHoverChange(true),
                  child: Padding(
                    padding: showSubmenuOnLeft
                        ? const EdgeInsets.only(right: submenuBridgeGap)
                        : const EdgeInsets.only(left: submenuBridgeGap),
                    child: Container(
                      width: submenuWidth,
                      constraints: BoxConstraints(
                        maxHeight: (maxH - menuTop - 16).clamp(180.0, 480.0),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xF51F2126),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.12),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.45),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _buildSubmenuItems(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _buildSubmenuItems() {
    switch (_activeSubmenu) {
      case _UuSubmenu.display:
        return [
          if (_qualities.isNotEmpty) ...[
            _SubmenuHeader(_l('画面质量', 'Image Quality')),
            for (final q in _qualities)
              _SubmenuCheckRow(
                child: q.child,
                checked: q.value == q.groupValue,
                onTap: () {
                  q.onChanged?.call(q.value);
                  _refreshMenuData();
                },
              ),
          ],
          if (_viewStyles.isNotEmpty) ...[
            _SubmenuDivider(),
            _SubmenuHeader(_l('画面比例', 'View Mode')),
            for (final v in _viewStyles)
              _SubmenuCheckRow(
                child: v.child,
                checked: v.value == v.groupValue,
                onTap: () {
                  v.onChanged?.call(v.value);
                  _refreshMenuData();
                },
              ),
          ],
          if (_cursorToggles.isNotEmpty) ...[
            _SubmenuDivider(),
            for (final t in _cursorToggles)
              _SubmenuCheckRow(
                child: t.child,
                checked: t.value,
                onTap: () {
                  t.onChanged?.call(!t.value);
                  _refreshMenuData();
                },
              ),
          ],
          if (_displayToggles.isNotEmpty) ...[
            _SubmenuDivider(),
            for (final t in _displayToggles)
              _SubmenuCheckRow(
                child: t.child,
                checked: t.value,
                onTap: () {
                  t.onChanged?.call(!t.value);
                  _refreshMenuData();
                },
              ),
          ],
          if (_codecs.isNotEmpty) ...[
            _SubmenuDivider(),
            _SubmenuHeader(_l('视频编码', 'Codec')),
            for (final c in _codecs)
              _SubmenuCheckRow(
                child: c.child,
                checked: c.value == c.groupValue,
                onTap: () {
                  c.onChanged?.call(c.value);
                  _refreshMenuData();
                },
              ),
          ],
        ];

      case _UuSubmenu.keyboard:
        return [
          _SubmenuActionRow(
            svg: 'keyboard',
            label: translate('Insert Ctrl + Alt + Del'),
            onTap: () {
              _closeMenu();
              bind.sessionCtrlAltDel(sessionId: widget.ffi.sessionId);
            },
          ),
          _SubmenuActionRow(
            svg: 'lock',
            label: translate('Insert Lock'),
            onTap: () {
              _closeMenu();
              bind.sessionLockScreen(sessionId: widget.ffi.sessionId);
            },
          ),
          if (_keyboardToggles.isNotEmpty) ...[
            _SubmenuDivider(),
            for (final t in _keyboardToggles)
              _SubmenuCheckRow(
                child: t.child,
                checked: t.value,
                onTap: () {
                  t.onChanged?.call(!t.value);
                  _refreshMenuData();
                },
              ),
          ],
        ];

      case _UuSubmenu.interact:
        final isRecording = widget.ffi.recordingModel.start;
        final voiceActive = widget.ffi.chatModel.voiceCallStatus.value !=
            VoiceCallStatus.notStarted;
        return [
          _SubmenuActionRow(
            svg: 'message-square',
            label: _l('聊天消息', translate('Chat')),
            onTap: () {
              _closeMenu();
              widget.ffi.chatModel.toggleChatOverlay();
            },
          ),
          _SubmenuActionRow(
            svg: voiceActive ? 'volume-x' : 'volume-2',
            label: voiceActive
                ? _l('结束语音通话', 'End Voice Call')
                : _l('发起语音通话', 'Voice Call'),
            onTap: () {
              _closeMenu();
              if (voiceActive) {
                bind.sessionCloseVoiceCall(sessionId: widget.ffi.sessionId);
              } else {
                bind.sessionRequestVoiceCall(sessionId: widget.ffi.sessionId);
              }
            },
          ),
          _SubmenuActionRow(
            svg: 'camera',
            label: _l('截屏', translate('Take screenshot')),
            onTap: () async {
              _closeMenu();
              final pi = widget.ffi.ffiModel.pi;
              if (pi.currentDisplay == kAllDisplayValue) {
                showToast(
                    translate('screenshot-merged-screen-not-supported-tip'));
                return;
              }
              await bind.sessionTakeScreenshot(
                  sessionId: widget.ffi.sessionId,
                  display: pi.currentDisplay);
            },
          ),
          _SubmenuActionRow(
            svg: 'video',
            label: isRecording
                ? _l('停止录屏', translate('Stop session recording'))
                : _l('开始录屏', translate('Start session recording')),
            onTap: () {
              _closeMenu();
              widget.ffi.recordingModel.toggle();
            },
          ),
        ];

      case _UuSubmenu.security:
        return [
          _SubmenuActionRow(
            svg: 'lock',
            label: _l('锁定远程屏幕', translate('Insert Lock')),
            onTap: () {
              _closeMenu();
              bind.sessionLockScreen(sessionId: widget.ffi.sessionId);
            },
          ),
          if (_privacyToggles.isNotEmpty) ...[
            _SubmenuDivider(),
            _SubmenuHeader(_l('隐私模式', translate('Privacy mode'))),
            for (final t in _privacyToggles)
              _SubmenuCheckRow(
                child: t.child,
                checked: t.value,
                onTap: () {
                  t.onChanged?.call(!t.value);
                  _refreshMenuData();
                },
              ),
          ],
        ];

      case _UuSubmenu.more:
        return [
          _SubmenuActionRow(
            svg: 'refresh-cw',
            label: _l('刷新画面', translate('Refresh')),
            onTap: () {
              _closeMenu();
              sessionRefreshVideo(
                  widget.ffi.sessionId, widget.ffi.ffiModel.pi);
            },
          ),
          if (!isTerminalMenuHidden())
            _SubmenuActionRow(
              svg: 'terminal',
              label: translate('Terminal'),
              onTap: () {
                _closeMenu();
                connect(context, widget.id, isTerminal: true);
              },
            ),
          if (!isTcpTunnelingMenuHidden())
            _SubmenuActionRow(
              svg: 'network',
              label: translate('TCP tunneling'),
              onTap: () {
                _closeMenu();
                connect(context, widget.id, isTcpTunneling: true);
              },
            ),
          if (!isViewCameraMenuHidden())
            _SubmenuActionRow(
              svg: 'video',
              label: translate('View camera'),
              onTap: () {
                _closeMenu();
                connect(context, widget.id, isViewCamera: true);
              },
            ),
          if (_controlItems.isNotEmpty) ...[
            _SubmenuDivider(),
            for (final c in _controlItems)
              _SubmenuCheckRow(
                child: c.child,
                checked: false,
                showCheckSlot: false,
                onTap: () {
                  _closeMenu();
                  c.onPressed?.call();
                },
              ),
          ],
        ];

      case _UuSubmenu.none:
        return const [];
    }
  }
}

class _CapsuleIconButton extends StatefulWidget {
  final String svg;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  const _CapsuleIconButton({
    required this.svg,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  @override
  State<_CapsuleIconButton> createState() => _CapsuleIconButtonState();
}

class _CapsuleIconButtonState extends State<_CapsuleIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.active
        ? Colors.white.withOpacity(0.18)
        : (_hovered ? Colors.white.withOpacity(0.12) : Colors.transparent);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.center,
            child: UuSvgIcon(
              widget.svg,
              size: 14.5,
              color: Colors.white.withOpacity(0.92),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatefulWidget {
  final String svg;
  final String label;
  final bool hasSubmenu;
  final bool selected;
  final bool danger;
  final VoidCallback onHover;
  final VoidCallback onTap;

  const _MenuRow({
    required this.svg,
    required this.label,
    this.hasSubmenu = false,
    this.selected = false,
    this.danger = false,
    required this.onHover,
    required this.onTap,
  });

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovered || widget.selected;
    final bg = active
        ? (widget.danger
            ? const Color(0xFFEF4444).withOpacity(0.16)
            : Colors.white.withOpacity(0.10))
        : Colors.transparent;
    final fg = widget.danger && active
        ? const Color(0xFFF87171)
        : Colors.white.withOpacity(0.92);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHover();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              UuSvgIcon(widget.svg, size: 15.5, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: fg,
                  ),
                ),
              ),
              if (widget.hasSubmenu)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: Colors.white.withOpacity(0.45),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubmenuHeader extends StatelessWidget {
  final String text;
  const _SubmenuHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 12, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: Colors.white.withOpacity(0.45),
        ),
      ),
    );
  }
}

class _SubmenuDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Container(height: 1, color: Colors.white.withOpacity(0.08)),
    );
  }
}

class _SubmenuActionRow extends StatefulWidget {
  final String svg;
  final String label;
  final VoidCallback onTap;

  const _SubmenuActionRow({
    required this.svg,
    required this.label,
    required this.onTap,
  });

  @override
  State<_SubmenuActionRow> createState() => _SubmenuActionRowState();
}

class _SubmenuActionRowState extends State<_SubmenuActionRow> {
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
        child: Container(
          height: 34,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color:
                _hovered ? Colors.white.withOpacity(0.10) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              UuSvgIcon(widget.svg,
                  size: 14.5, color: Colors.white.withOpacity(0.85)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withOpacity(0.90),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubmenuCheckRow extends StatefulWidget {
  final Widget child;
  final bool checked;
  final bool showCheckSlot;
  final VoidCallback onTap;

  const _SubmenuCheckRow({
    required this.child,
    required this.checked,
    this.showCheckSlot = true,
    required this.onTap,
  });

  @override
  State<_SubmenuCheckRow> createState() => _SubmenuCheckRowState();
}

class _SubmenuCheckRowState extends State<_SubmenuCheckRow> {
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
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color:
                _hovered ? Colors.white.withOpacity(0.10) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: DefaultTextStyle(
            style: TextStyle(
              fontSize: 12.5,
              color: widget.checked
                  ? const Color(0xFF60A5FA)
                  : Colors.white.withOpacity(0.88),
              fontWeight: widget.checked ? FontWeight.w500 : FontWeight.w400,
            ),
            child: Row(
              children: [
                if (widget.showCheckSlot) ...[
                  SizedBox(
                    width: 16,
                    child: widget.checked
                        ? const Icon(Icons.check_rounded,
                            size: 14, color: Color(0xFF60A5FA))
                        : null,
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(child: widget.child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sunlogin-style dark remote window top bar with multi-monitor tab support.
class UuRemoteWindowTopBar extends StatefulWidget {
  final DesktopTabController controller;
  final Future<bool> Function()? onWindowClose;

  const UuRemoteWindowTopBar({
    Key? key,
    required this.controller,
    this.onWindowClose,
  }) : super(key: key);

  @override
  State<UuRemoteWindowTopBar> createState() => _UuRemoteWindowTopBarState();
}

class _UuRemoteWindowTopBarState extends State<UuRemoteWindowTopBar> {
  int _lastClickTime = 0;

  bool get _isZh {
    final lang = bind.mainGetLocalOption(key: 'lang').toLowerCase();
    return lang.isEmpty || lang.startsWith('zh');
  }

  void _handleDoubleTap() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastClickTime;
    _lastClickTime = now;
    if (elapsed < bind.getDoubleClickTime()) {
      toggleMaximize(false).then((v) => stateGlobal.setMaximized(v));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      decoration: const BoxDecoration(
        color: Color(0xFF181A1F),
        border: Border(
          bottom: BorderSide(color: Color(0xFF282B33), width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleDoubleTap,
              onPanStart: (_) => startDragging(false),
              child: Obx(() {
                final tabState = widget.controller.state.value;
                final tabs = tabState.tabs;
                final selectedIdx = tabState.selected;

                final items = <Widget>[];
                for (var tIdx = 0; tIdx < tabs.length; tIdx++) {
                  final tab = tabs[tIdx];
                  final isTabSelected = tIdx == selectedIdx;
                  final ffi = Get.isRegistered<FFI>(tag: tab.key)
                      ? Get.find<FFI>(tag: tab.key)
                      : null;

                  if (ffi != null) {
                    items.add(_RemotePeerTabsGroup(
                      tab: tab,
                      tabIndex: tIdx,
                      isTabSelected: isTabSelected,
                      ffi: ffi,
                      controller: widget.controller,
                      isZh: _isZh,
                    ));
                  } else {
                    items.add(_DarkRemoteTabChip(
                      label: tab.label,
                      selected: isTabSelected,
                      qualityTag: null,
                      onTap: () => widget.controller.jumpTo(tIdx),
                      onClose: tab.closable
                          ? () => tab.onTabCloseButton?.call()
                          : null,
                    ));
                  }
                }

                // Add '+' button right after tabs
                items.add(_DarkTopBarIconButton(
                  tooltip: _isZh ? '新建连接' : translate('New Connection'),
                  width: 30,
                  height: 33,
                  onTap: () =>
                      rustDeskWinManager.call(WindowType.Main, kWindowMainWindowOnTop, ''),
                  child: Icon(
                    Icons.add_rounded,
                    size: 16,
                    color: Colors.white.withOpacity(0.65),
                  ),
                ));

                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: items,
                  ),
                );
              }),
            ),
          ),
          // Right side: Fullscreen, Minimize, Maximize, Close
          Obx(() {
            final fs = stateGlobal.fullscreen.value;
            return _DarkTopBarIconButton(
              tooltip: fs
                  ? (_isZh ? '退出全屏' : 'Exit Fullscreen')
                  : (_isZh ? '全屏' : 'Fullscreen'),
              width: 38,
              height: 33,
              onTap: () => stateGlobal.setFullscreen(!fs),
              child: UuSvgIcon(
                fs ? 'minimize' : 'maximize',
                size: 13.5,
                color: Colors.white.withOpacity(0.75),
              ),
            );
          }),
          _DarkTopBarIconButton(
            tooltip: translate('Minimize'),
            width: 38,
            height: 33,
            onTap: () =>
                WindowController.fromWindowId(stateGlobal.windowId).minimize(),
            child: Container(
              width: 10,
              height: 1.2,
              color: Colors.white.withOpacity(0.78),
            ),
          ),
          Obx(() {
            final maxed = stateGlobal.isMaximized.value;
            return _DarkTopBarIconButton(
              tooltip: translate(maxed ? 'Restore' : 'Maximize'),
              width: 38,
              height: 33,
              onTap: () => toggleMaximize(false)
                  .then((v) => stateGlobal.setMaximized(v)),
              child: maxed
                  ? Icon(Icons.filter_none_rounded,
                      size: 11.5, color: Colors.white.withOpacity(0.78))
                  : Container(
                      width: 9.5,
                      height: 9.5,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.white.withOpacity(0.78),
                          width: 1.15,
                        ),
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
            );
          }),
          _DarkTopBarIconButton(
            tooltip: translate('Close'),
            width: 40,
            height: 33,
            isClose: true,
            onTap: () async {
              final ok = await widget.onWindowClose?.call() ?? true;
              if (ok) {
                Future.delayed(Duration.zero, () async {
                  await WindowController.fromWindowId(stateGlobal.windowId)
                      .close();
                });
              }
            },
            child: Icon(
              Icons.close_rounded,
              size: 15,
              color: Colors.white.withOpacity(0.82),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemotePeerTabsGroup extends StatelessWidget {
  final TabInfo tab;
  final int tabIndex;
  final bool isTabSelected;
  final FFI ffi;
  final DesktopTabController controller;
  final bool isZh;

  const _RemotePeerTabsGroup({
    required this.tab,
    required this.tabIndex,
    required this.isTabSelected,
    required this.ffi,
    required this.controller,
    required this.isZh,
  });

  String _qualityLabel(String raw) {
    switch (raw) {
      case 'best':
      case 'good':
        return isZh ? '高清' : 'HD';
      case 'balanced':
        return isZh ? '均衡' : 'Balanced';
      case 'low':
        return isZh ? '流畅' : 'Smooth';
      default:
        return isZh ? '流畅' : 'Auto';
    }
  }

  @override
  Widget build(BuildContext context) {
    final curDisplayRx = CurrentDisplayState.find(tab.key);
    return Obx(() {
      final pi = ffi.ffiModel.pi;
      final isSet = pi.isSet.value;
      final displaysCount = pi.displaysCount.value;
      final curDisplay = curDisplayRx.value;
      final remark =
          bind.mainGetPeerOptionSync(id: tab.key, key: 'alias').trim();
      final sessionHost = isSet ? pi.hostname.trim() : '';
      final peerTitle = remark.isNotEmpty
          ? remark
          : (sessionHost.isNotEmpty
              ? sessionHost
              : getDesktopTabLabel(tab.key, ''));

      final qualityTag = isSet ? (isZh ? '流畅' : 'HD') : null;

      if (isSet && displaysCount > 1 && pi.displays.length > 1) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < pi.displays.length; i++)
              _DarkRemoteTabChip(
                label: isZh
                    ? '$peerTitle · 屏${i + 1}'
                    : '$peerTitle · #${i + 1}',
                selected: isTabSelected && curDisplay == i,
                qualityTag: i == curDisplay ? qualityTag : null,
                onTap: () {
                  if (!isTabSelected) {
                    controller.jumpTo(tabIndex);
                  }
                  if (curDisplay != i) {
                    openMonitorInTheSameTab(i, ffi, pi, updateCursorPos: false);
                  }
                },
                onClose: tab.closable
                    ? () => tab.onTabCloseButton?.call()
                    : null,
              ),
          ],
        );
      }

      return _DarkRemoteTabChip(
        label: peerTitle,
        selected: isTabSelected,
        qualityTag: qualityTag,
        onTap: () => controller.jumpTo(tabIndex),
        onClose: tab.closable ? () => tab.onTabCloseButton?.call() : null,
      );
    });
  }
}

class _DarkRemoteTabChip extends StatefulWidget {
  final String label;
  final bool selected;
  final String? qualityTag;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  const _DarkRemoteTabChip({
    required this.label,
    required this.selected,
    this.qualityTag,
    required this.onTap,
    this.onClose,
  });

  @override
  State<_DarkRemoteTabChip> createState() => _DarkRemoteTabChipState();
}

class _DarkRemoteTabChipState extends State<_DarkRemoteTabChip> {
  bool _hovered = false;
  bool _closeHovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.selected
        ? const Color(0xFF252830)
        : (_hovered ? const Color(0xFF20232A) : Colors.transparent);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 120, maxWidth: 240),
          padding: const EdgeInsets.only(left: 12, right: 8),
          decoration: BoxDecoration(
            color: bg,
            border: const Border(
              right: BorderSide(color: Color(0xFF282B33), width: 1),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const UuSvgIcon(
                'signal',
                size: 13,
                color: Color(0xFF22C55E),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight:
                        widget.selected ? FontWeight.w500 : FontWeight.w400,
                    color: widget.selected
                        ? Colors.white.withOpacity(0.95)
                        : Colors.white.withOpacity(0.65),
                  ),
                ),
              ),
              if (widget.qualityTag != null) ...[
                const SizedBox(width: 7),
                Text(
                  widget.qualityTag!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF60A5FA),
                  ),
                ),
              ],
              if (widget.onClose != null) ...[
                const SizedBox(width: 8),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _closeHovered = true),
                  onExit: (_) => setState(() => _closeHovered = false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onClose,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: _closeHovered
                            ? Colors.white.withOpacity(0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.close_rounded,
                        size: 12.5,
                        color: Colors.white
                            .withOpacity(_closeHovered ? 0.95 : 0.55),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DarkTopBarIconButton extends StatefulWidget {
  final String tooltip;
  final double width;
  final double height;
  final bool isClose;
  final bool dark;
  final VoidCallback onTap;
  final Widget child;
  final Widget Function(bool hovered)? builder;

  const _DarkTopBarIconButton({
    required this.tooltip,
    required this.width,
    required this.height,
    this.isClose = false,
    this.dark = true,
    required this.onTap,
    required this.child,
    this.builder,
  });

  @override
  State<_DarkTopBarIconButton> createState() => _DarkTopBarIconButtonState();
}

class _DarkTopBarIconButtonState extends State<_DarkTopBarIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? (widget.isClose
            ? const Color(0xFFE81123)
            : (widget.dark
                ? Colors.white.withOpacity(0.10)
                : Colors.black.withOpacity(0.06)))
        : Colors.transparent;
    final child =
        widget.builder != null ? widget.builder!(_hovered) : widget.child;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: widget.width,
            height: widget.height,
            color: bg,
            alignment: Alignment.center,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Palette for the auxiliary window title bars. File transfer / port forward
/// use the light chrome (matching the main window); terminal / camera keep
/// the dark chrome.
class _SubBarPalette {
  final bool dark;
  const _SubBarPalette(this.dark);

  Color get bg => dark ? const Color(0xFF181A1F) : Colors.white;
  Color get border => dark ? const Color(0xFF282B33) : const Color(0xFFECEFF4);
  Color get labelBg =>
      dark ? Colors.white.withOpacity(0.08) : const Color(0xFFEAF2FF);
  Color get labelIcon =>
      dark ? const Color(0xFF60A5FA) : const Color(0xFF1E6BFF);
  Color get title =>
      dark ? Colors.white.withOpacity(0.92) : const Color(0xFF1E293B);
  Color get separator =>
      dark ? Colors.white.withOpacity(0.12) : const Color(0xFFE8EDF4);
  Color get tabSelectedBg =>
      dark ? const Color(0xFF252830) : const Color(0xFFEDF4FF);
  Color get tabHoverBg =>
      dark ? const Color(0xFF20232A) : const Color(0xFFF4F6FA);
  Color get tabTextSelected =>
      dark ? Colors.white.withOpacity(0.95) : const Color(0xFF1E6BFF);
  Color get tabText =>
      dark ? Colors.white.withOpacity(0.62) : const Color(0xFF64748B);
  Color get tabIconSelected =>
      dark ? Colors.white.withOpacity(0.92) : const Color(0xFF1E6BFF);
  Color get tabIcon =>
      dark ? Colors.white.withOpacity(0.55) : const Color(0xFF64748B);
  Color get accentLine =>
      dark ? const Color(0xFF3B82F6) : const Color(0xFF1E6BFF);
  Color get closeHoverBg =>
      dark ? Colors.white.withOpacity(0.14) : const Color(0xFFE2E8F4);
  Color get closeGlyph =>
      dark ? Colors.white.withOpacity(0.55) : const Color(0xFF64748B);
  Color get closeGlyphHover =>
      dark ? Colors.white.withOpacity(0.95) : const Color(0xFF1E293B);
  Color get controlGlyph =>
      dark ? Colors.white.withOpacity(0.78) : const Color(0xFF334155);
  Color get controlSubtle =>
      dark ? Colors.white.withOpacity(0.68) : const Color(0xFF475569);
}

/// Custom title bar for auxiliary windows (file transfer, terminal, port
/// forwarding and camera viewing). Light chrome for file transfer and port
/// forwarding, dark chrome for terminal and camera viewing — the latter
/// matches [UuRemoteWindowTopBar].
class UuSubWindowTopBar extends StatefulWidget {
  final DesktopTabController controller;
  final Future<bool> Function()? onWindowClose;
  final TabBuilder? tabBuilder;
  final TabMenuBuilder? tabMenuBuilder;
  final LabelGetter? labelGetter;
  final VoidCallback? onAddTab;
  final String? addTabTooltip;

  const UuSubWindowTopBar({
    Key? key,
    required this.controller,
    this.onWindowClose,
    this.tabBuilder,
    this.tabMenuBuilder,
    this.labelGetter,
    this.onAddTab,
    this.addTabTooltip,
  }) : super(key: key);

  @override
  State<UuSubWindowTopBar> createState() => _UuSubWindowTopBarState();
}

class _UuSubWindowTopBarState extends State<UuSubWindowTopBar> {
  int _lastClickTime = 0;

  bool get _isZh {
    final lang = bind.mainGetLocalOption(key: 'lang').toLowerCase();
    return lang.isEmpty || lang.startsWith('zh');
  }

  bool get _lightBar =>
      widget.controller.tabType == DesktopTabType.fileTransfer ||
      widget.controller.tabType == DesktopTabType.portForward;

  void _handleDoubleTap() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastClickTime;
    _lastClickTime = now;
    if (elapsed < bind.getDoubleClickTime()) {
      toggleMaximize(false).then((v) => stateGlobal.setMaximized(v));
    }
  }

  String _windowTitle(DesktopTabType type) {
    switch (type) {
      case DesktopTabType.fileTransfer:
        return _isZh ? '文件传输' : 'File Transfer';
      case DesktopTabType.terminal:
        return _isZh ? '终端' : 'Terminal';
      case DesktopTabType.portForward:
        return _isZh ? '端口映射' : 'Port Forward';
      case DesktopTabType.viewCamera:
        return _isZh ? '查看摄像头' : 'View Camera';
      default:
        return '';
    }
  }

  IconData _windowIcon(DesktopTabType type) {
    switch (type) {
      case DesktopTabType.fileTransfer:
        return Icons.folder_copy_outlined;
      case DesktopTabType.terminal:
        return Icons.terminal_rounded;
      case DesktopTabType.portForward:
        return Icons.lan_outlined;
      case DesktopTabType.viewCamera:
        return Icons.videocam_outlined;
      default:
        return Icons.window_rounded;
    }
  }

  Widget _buildWindowLabel(DesktopTabType type, _SubBarPalette pal) {
    return Container(
      padding: const EdgeInsets.only(left: 12, right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: pal.labelBg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              _windowIcon(type),
              size: 13,
              color: pal.labelIcon,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _windowTitle(type),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: pal.title,
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 1,
            height: 14,
            color: pal.separator,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.controller.tabType;
    final pal = _SubBarPalette(!_lightBar);
    void maximizePress() {
      toggleMaximize(false).then((v) => stateGlobal.setMaximized(v));
    }

    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: pal.bg,
        border: Border(
          bottom: BorderSide(color: pal.border, width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleDoubleTap,
              onPanStart: (_) => startDragging(false),
              child: Row(
                children: [
                  _buildWindowLabel(type, pal),
                  Expanded(
                    child: Obx(() {
                      final tabState = widget.controller.state.value;
                      final tabs = tabState.tabs;
                      final selectedIdx = tabState.selected;
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < tabs.length; i++)
                              _SubTabChip(
                                key: ValueKey('${type.name}:${tabs[i].key}'),
                                tab: tabs[i],
                                selected: i == selectedIdx,
                                pal: pal,
                                tabBuilder: widget.tabBuilder,
                                tabMenuBuilder: widget.tabMenuBuilder,
                                labelGetter: widget.labelGetter,
                                onTap: () => widget.controller.jumpTo(i),
                              ),
                          ],
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
          ),
          _DarkTopBarIconButton(
            dark: pal.dark,
            tooltip: widget.addTabTooltip ??
                (_isZh ? '新建连接' : translate('New Connection')),
            width: 36,
            height: 35,
            onTap: widget.onAddTab ??
                () => rustDeskWinManager.call(
                    WindowType.Main, kWindowMainWindowOnTop, ''),
            child: const SizedBox.shrink(),
            builder: (hovered) => Icon(
              Icons.add_rounded,
              size: 17,
              color: pal.dark
                  ? Colors.white.withOpacity(hovered ? 0.92 : 0.68)
                  : pal.controlSubtle,
            ),
          ),
          _DarkTopBarIconButton(
            dark: pal.dark,
            tooltip: translate('Minimize'),
            width: 40,
            height: 35,
            onTap: () =>
                WindowController.fromWindowId(stateGlobal.windowId).minimize(),
            child: const SizedBox.shrink(),
            builder: (_) => Container(
              width: 10,
              height: 1.2,
              color: pal.controlGlyph,
            ),
          ),
          Obx(() {
            final maxed = stateGlobal.isMaximized.value;
            return _DarkTopBarIconButton(
              dark: pal.dark,
              tooltip: translate(maxed ? 'Restore' : 'Maximize'),
              width: 40,
              height: 35,
              onTap: maximizePress,
              child: const SizedBox.shrink(),
              builder: (_) => maxed
                  ? Icon(Icons.filter_none_rounded,
                      size: 11.5, color: pal.controlGlyph)
                  : Container(
                      width: 9.5,
                      height: 9.5,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: pal.controlGlyph,
                          width: 1.15,
                        ),
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
            );
          }),
          _DarkTopBarIconButton(
            dark: pal.dark,
            tooltip: translate('Close'),
            width: 40,
            height: 35,
            isClose: true,
            onTap: () async {
              final ok = await widget.onWindowClose?.call() ?? true;
              if (ok) {
                Future.delayed(Duration.zero, () async {
                  await WindowController.fromWindowId(stateGlobal.windowId)
                      .close();
                });
              }
            },
            child: const SizedBox.shrink(),
            builder: (hovered) => Icon(
              Icons.close_rounded,
              size: 15,
              color: hovered ? Colors.white : pal.controlGlyph,
            ),
          ),
        ],
      ),
    );
  }
}

class _SubTabChip extends StatefulWidget {
  final TabInfo tab;
  final bool selected;
  final _SubBarPalette pal;
  final TabBuilder? tabBuilder;
  final TabMenuBuilder? tabMenuBuilder;
  final LabelGetter? labelGetter;
  final VoidCallback onTap;

  const _SubTabChip({
    Key? key,
    required this.tab,
    required this.selected,
    required this.pal,
    this.tabBuilder,
    this.tabMenuBuilder,
    this.labelGetter,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_SubTabChip> createState() => _SubTabChipState();
}

class _SubTabChipState extends State<_SubTabChip> {
  bool _hovered = false;
  bool _closeHovered = false;

  Widget _buildLabel() {
    final pal = widget.pal;
    final textColor = widget.selected ? pal.tabTextSelected : pal.tabText;
    Widget build(String text) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: Tooltip(
            message: text,
            waitDuration: const Duration(milliseconds: 600),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w400,
                color: textColor,
              ),
            ),
          ),
        );
    final getter = widget.labelGetter;
    if (getter == null) return build(widget.tab.label);
    return Obx(() => build(getter(widget.tab.key).value));
  }

  Widget _buildContent() {
    final tab = widget.tab;
    final pal = widget.pal;
    final showIcon = tab.selectedIcon != null && tab.unselectedIcon != null;
    final iconColor = widget.selected ? pal.tabIconSelected : pal.tabIcon;
    final icon = Offstage(
      offstage: !showIcon,
      child: Icon(
        widget.selected ? tab.selectedIcon : tab.unselectedIcon,
        size: 14,
        color: iconColor,
      ).paddingOnly(right: 6),
    );
    final label = _buildLabel();
    final content = widget.tabBuilder != null
        ? widget.tabBuilder!(tab.key, icon, label, TabThemeConf(iconSize: 14))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [icon, label],
          );
    if (widget.tabMenuBuilder == null) return content;
    return Listener(
      onPointerDown: (e) {
        if (e.kind != ui.PointerDeviceKind.mouse) return;
        if (e.buttons == 2) {
          showRightMenu(
            (cancel) => widget.tabMenuBuilder!(tab.key),
            target: e.position,
          );
        }
      },
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final bg = widget.selected
        ? pal.tabSelectedBg
        : (_hovered ? pal.tabHoverBg : Colors.transparent);
    final showClose =
        widget.tab.closable && widget.tab.onTabCloseButton != null;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered || _closeHovered) {
          setState(() {
            _hovered = false;
            _closeHovered = false;
          });
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 108, maxWidth: 240),
          padding: const EdgeInsets.only(left: 12, right: 8),
          decoration: BoxDecoration(
            color: bg,
            border: Border(
              right: BorderSide(color: pal.border, width: 1),
              bottom: BorderSide(
                color: widget.selected ? pal.accentLine : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildContent(),
              if (showClose) ...[
                const SizedBox(width: 8),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _closeHovered = true),
                  onExit: (_) => setState(() => _closeHovered = false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.tab.onTabCloseButton,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: _closeHovered
                            ? pal.closeHoverBg
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.close_rounded,
                        size: 12.5,
                        color: _closeHovered
                            ? pal.closeGlyphHover
                            : pal.closeGlyph,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
