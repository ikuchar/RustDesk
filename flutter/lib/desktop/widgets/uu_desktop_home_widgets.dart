import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/uu_popup_menu.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';

/// Application-layer toggle for allowing incoming remote assistance.
/// Keeps the Windows background service running at all times without UAC prompts.
class RemoteAssistController {
  static const String _blockedSentinel = '__REMOTE_ASSIST_DISABLED__';
  static const String _backupOptionKey = 'uu-saved-id-whitelist';

  static final RxBool allowed = true.obs;
  static bool _initialized = false;

  static void ensureInit() {
    if (_initialized) return;
    _initialized = true;
    try {
      final current = bind.mainGetOptionSync(key: kOptionIdWhitelist).trim();
      allowed.value = current != _blockedSentinel;
    } catch (_) {
      allowed.value = true;
    }
  }

  static Future<void> setAllowed(bool value) async {
    ensureInit();
    if (value) {
      final saved = bind.getLocalFlutterOption(k: _backupOptionKey);
      final restored = (saved == _blockedSentinel) ? '' : saved;
      await bind.mainSetOption(key: kOptionIdWhitelist, value: restored);
      allowed.value = true;
    } else {
      final current = bind.mainGetOptionSync(key: kOptionIdWhitelist).trim();
      if (current != _blockedSentinel) {
        await bind.setLocalFlutterOption(k: _backupOptionKey, v: current);
      }
      await bind.mainSetOption(
          key: kOptionIdWhitelist, value: _blockedSentinel);
      allowed.value = false;
    }
  }
}

enum UuNavSection {
  deviceDetail,
  allDevices,
  startAssist,
  recentDevices,
  discoveredDevices,
  favorites,
  settings,
}

class UuPalette {
  final bool isDark;

  const UuPalette(this.isDark);

  Color get sidebarBg =>
      isDark ? const Color(0xFF141821) : const Color(0xFFF5F7FA);
  Color get canvasBg => isDark ? const Color(0xFF0F1219) : Colors.white;
  Color get cardBg => isDark ? const Color(0xFF171C27) : Colors.white;
  Color get subtleBg =>
      isDark ? const Color(0xFF1C2230) : const Color(0xFFF8FAFC);
  Color get border =>
      isDark ? const Color(0xFF252D3D) : const Color(0xFFE8EDF4);
  Color get divider =>
      isDark ? const Color(0xFF222938) : const Color(0xFFECEFF4);
  Color get accent =>
      isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB);
  Color get sidebarActiveBg =>
      isDark ? const Color(0xFF233553) : const Color(0xFFD3E3FC);
  Color get sidebarHoverBg =>
      isDark ? const Color(0xFF1D2738) : const Color(0xFFE5ECF6);
  Color get textPrimary =>
      isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
  Color get textSecondary =>
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get textMuted =>
      isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
}

bool _isZhLocale(BuildContext context) {
  final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
  if (lang.toLowerCase().startsWith('zh')) {
    return true;
  }
  final opt = bind.mainGetLocalOption(key: 'lang').toLowerCase();
  return opt.startsWith('zh') || opt.isEmpty;
}

String _uuLabel(BuildContext context, String zh, String en) {
  return _isZhLocale(context) ? zh : en;
}

final Map<String, String> _localAliasOverrides = {};

String _peerLocalAlias(String id) {
  final normalized = trimID(id);
  try {
    if (normalized.isNotEmpty) {
      final v = bind.mainGetPeerOptionSync(id: normalized, key: 'alias').trim();
      if (v.isNotEmpty) return v;
    }
    if (id != normalized && id.isNotEmpty) {
      return bind.mainGetPeerOptionSync(id: id, key: 'alias').trim();
    }
  } catch (_) {}
  return '';
}

String peerRemark(Peer peer) {
  final normalized = trimID(peer.id);
  if (normalized.isNotEmpty && _localAliasOverrides.containsKey(normalized)) {
    return _localAliasOverrides[normalized]!;
  }
  final alias = peer.alias.trim();
  if (alias.isNotEmpty) {
    return alias;
  }
  final accountAlias = gFFI.abModel.personalAliasFor(peer.id);
  if (accountAlias.isNotEmpty) {
    return accountAlias;
  }
  return _peerLocalAlias(peer.id);
}

String peerDeviceName(Peer peer, {bool isLocal = false}) {
  final host = peer.hostname.trim();
  if (Platform.isWindows) {
    final localHost = Platform.localHostname.trim();
    if (localHost.isNotEmpty &&
        (isLocal || host.toLowerCase() == localHost.toLowerCase())) {
      return localHost;
    }
  }
  if (host.isNotEmpty) {
    return host;
  }
  return formatID(peer.id);
}

String peerDisplayName(Peer peer, {bool isLocal = false}) {
  final remark = peerRemark(peer);
  if (remark.isNotEmpty) {
    return remark;
  }
  return peerDeviceName(peer, isLocal: isLocal);
}

/// Decode the peer's preview wallpaper ahead of time (while the pointer rests
/// on its list row) so the detail view paints it on the first frame. Must use
/// the same ResizeImage key as the detail view's Image.file(cacheWidth: ...).
void warmPeerWallpaperPreview(BuildContext context, String peerId) {
  try {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) return;
    final candidate =
        '$localAppData\\RustDesk\\previews\\wallpaper_$peerId.png';
    if (!File(candidate).existsSync()) return;
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final width = (820 * dpr).round().clamp(480, 1640).toInt();
    final provider =
        ResizeImage.resizeIfNeeded(width, null, FileImage(File(candidate)));
    precacheImage(provider, context).catchError((_) {});
  } catch (_) {}
}

Future<bool> applyPeerAlias(Peer peer, String alias) async {
  final newAlias = alias.trim();
  final normalized = trimID(peer.id);
  if (normalized.isNotEmpty) {
    _localAliasOverrides[normalized] = newAlias;
  }
  void patchList(Iterable<Peer> list) {
    for (final p in list) {
      if (p.id == peer.id ||
          (normalized.isNotEmpty && trimID(p.id) == normalized)) {
        p.alias = newAlias;
      }
    }
  }

  patchList(gFFI.abModel.currentAbPeers);
  patchList(gFFI.abModel.peersModel.peers);
  patchList(gFFI.groupModel.peers);
  patchList(gFFI.groupModel.peersModel.peers);
  patchList(gFFI.recentPeersModel.peers);
  patchList(gFFI.favoritePeersModel.peers);
  patchList(gFFI.lanPeersModel.peers);
  peer.alias = newAlias;
  if (normalized.isNotEmpty) {
    await bind.mainSetPeerAlias(id: normalized, alias: newAlias);
    refreshDesktopTabLabel(normalized);
  }
  if (peer.id != normalized) {
    await bind.mainSetPeerAlias(id: peer.id, alias: newAlias);
    refreshDesktopTabLabel(peer.id);
  }
  bind.mainLoadRecentPeers();
  bind.mainLoadFavPeers();
  if (!gFFI.userModel.isLogin) {
    return true;
  }
  final synced = await gFFI.abModel.syncAlias(
    id: peer.id,
    alias: newAlias,
    username: peer.username,
    hostname: peer.hostname,
    platform: peer.platform,
  );
  if (!synced) {
    debugPrint('applyPeerAlias: account sync failed for ${peer.id}');
  }
  return synced;
}

class UuDesktopSidebar extends StatefulWidget {
  final List<Peer> devices;
  final UuNavSection currentSection;
  final String? selectedPeerId;
  final ValueChanged<Peer> onSelectDevice;
  final ValueChanged<Peer> onConnectDevice;
  final VoidCallback onSelectAllDevices;
  final VoidCallback onSelectStartAssist;
  final VoidCallback onSelectRecent;
  final VoidCallback onSelectDiscovered;
  final VoidCallback onSelectFavorites;
  final VoidCallback onSelectSettings;
  final Widget? statusWidget;

  const UuDesktopSidebar({
    Key? key,
    required this.devices,
    required this.currentSection,
    required this.selectedPeerId,
    required this.onSelectDevice,
    required this.onConnectDevice,
    required this.onSelectAllDevices,
    required this.onSelectStartAssist,
    required this.onSelectRecent,
    required this.onSelectDiscovered,
    required this.onSelectFavorites,
    required this.onSelectSettings,
    this.statusWidget,
  }) : super(key: key);

  @override
  State<UuDesktopSidebar> createState() => _UuDesktopSidebarState();
}

class _UuDesktopSidebarState extends State<UuDesktopSidebar> {
  bool _myDevicesExpanded = true;
  bool _remoteAssistExpanded = true;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = UuPalette(isDark);
    final displayedDevices = widget.devices.take(6).toList();

    return Container(
      width: 232,
      decoration: BoxDecoration(
        color: palette.sidebarBg,
        border: Border(
          right: BorderSide(color: palette.divider, width: 1),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
              children: [
                _SectionHeader(
                  palette: palette,
                  svgIcon: 'laptop',
                  title: _uuLabel(context, '我的设备', 'My Devices'),
                  expanded: _myDevicesExpanded,
                  onTap: () => setState(
                      () => _myDevicesExpanded = !_myDevicesExpanded),
                ),
                if (_myDevicesExpanded) ...[
                  const SizedBox(height: 4),
                  for (final peer in displayedDevices)
                    _SidebarDeviceItem(
                      palette: palette,
                      peer: peer,
                      selected:
                          widget.currentSection == UuNavSection.deviceDetail &&
                              widget.selectedPeerId == peer.id,
                      onTap: () => widget.onSelectDevice(peer),
                      onDoubleTap: () => widget.onConnectDevice(peer),
                    ),
                  _SidebarActionItem(
                    palette: palette,
                    svgIcon: 'layout-grid',
                    iconColor: palette.accent,
                    label: _uuLabel(context, '全部设备', 'All Devices'),
                    selected: widget.currentSection == UuNavSection.allDevices,
                    onTap: widget.onSelectAllDevices,
                  ),
                ],
                const SizedBox(height: 16),
                _SectionHeader(
                  palette: palette,
                  svgIcon: 'network',
                  title: _uuLabel(context, '远程协助', 'Remote Assistance'),
                  expanded: _remoteAssistExpanded,
                  onTap: () => setState(
                      () => _remoteAssistExpanded = !_remoteAssistExpanded),
                ),
                if (_remoteAssistExpanded) ...[
                  const SizedBox(height: 4),
                  _SidebarActionItem(
                    palette: palette,
                    svgIcon: 'monitor',
                    iconColor: palette.accent,
                    label: _uuLabel(context, '开始协助', 'Start Assistance'),
                    selected: widget.currentSection == UuNavSection.startAssist,
                    onTap: widget.onSelectStartAssist,
                  ),
                  _SidebarActionItem(
                    palette: palette,
                    svgIcon: 'bookmark',
                    iconColor: palette.accent,
                    label: _uuLabel(context, '收藏设备', 'Favorites'),
                    selected: widget.currentSection == UuNavSection.favorites,
                    onTap: widget.onSelectFavorites,
                  ),
                  _SidebarActionItem(
                    palette: palette,
                    svgIcon: 'history',
                    iconColor: palette.accent,
                    label: _uuLabel(context, '最近访问', 'Recent'),
                    selected:
                        widget.currentSection == UuNavSection.recentDevices,
                    onTap: widget.onSelectRecent,
                  ),
                  _SidebarActionItem(
                    palette: palette,
                    svgIcon: 'radar',
                    iconColor: palette.accent,
                    label: _uuLabel(context, '发现', 'Discover'),
                    selected:
                        widget.currentSection == UuNavSection.discoveredDevices,
                    onTap: widget.onSelectDiscovered,
                  ),
                ],
              ],
            ),
          ),
          if (widget.statusWidget != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: widget.statusWidget!,
            ),
          if (!bind.isDisableSettings())
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: palette.divider, width: 1),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: _SidebarFooterButton(
                palette: palette,
                svgIcon: 'bolt',
                label: translate('Settings'),
                selected: widget.currentSection == UuNavSection.settings,
                onTap: widget.onSelectSettings,
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatefulWidget {
  final UuPalette palette;
  final String svgIcon;
  final String title;
  final bool expanded;
  final VoidCallback onTap;

  const _SectionHeader({
    required this.palette,
    required this.svgIcon,
    required this.title,
    required this.expanded,
    required this.onTap,
  });

  @override
  State<_SectionHeader> createState() => _SectionHeaderState();
}

class _SectionHeaderState extends State<_SectionHeader> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color:
                _hovered ? widget.palette.sidebarHoverBg : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              UuSvgIcon(widget.svgIcon,
                  size: 16, color: widget.palette.textPrimary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: widget.palette.textPrimary,
                  ),
                ),
              ),
              Icon(
                widget.expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: widget.palette.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarDeviceItem extends StatefulWidget {
  final UuPalette palette;
  final Peer peer;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  const _SidebarDeviceItem({
    required this.palette,
    required this.peer,
    required this.selected,
    required this.onTap,
    required this.onDoubleTap,
  });

  @override
  State<_SidebarDeviceItem> createState() => _SidebarDeviceItemState();
}

class _SidebarDeviceItemState extends State<_SidebarDeviceItem> {
  bool _hovered = false;
  DateTime? _lastTapAt;

  // A plain GestureDetector with both onTap and onDoubleTap makes every
  // single click wait for the double-tap timeout (~300ms) before onTap
  // fires, which made opening a device feel slow. Fire onTap immediately and
  // only treat a second click inside the window as a double click.
  void _handleTap() {
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 300)) {
      _lastTapAt = null;
      widget.onDoubleTap();
    } else {
      _lastTapAt = now;
      widget.onTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    // Keep the hover colour's RGB with zero alpha at rest so the implicit
    // colour animation fades alpha only instead of flashing through grey.
    final Color bg;
    if (widget.selected) {
      bg = p.sidebarActiveBg;
    } else if (_hovered) {
      bg = p.sidebarHoverBg;
    } else {
      bg = p.sidebarHoverBg.withAlpha(0);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        warmPeerWallpaperPreview(context, widget.peer.id);
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: _handleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          margin: const EdgeInsets.symmetric(vertical: 2),
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (widget.selected)
                Positioned(
                  left: 0,
                  top: 9,
                  bottom: 9,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 22, right: 10),
                child: Row(
                  children: [
                    _PlatformMiniBadge(
                      platform: widget.peer.platform,
                      online: widget.peer.online,
                      palette: p,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        peerDisplayName(widget.peer),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: widget.selected ? p.accent : p.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlatformMiniBadge extends StatelessWidget {
  final String platform;
  final bool online;
  final UuPalette palette;

  const _PlatformMiniBadge({
    required this.platform,
    required this.online,
    required this.palette,
  });

  IconData _platformIcon() {
    switch (platform) {
      case kPeerPlatformMacOS:
        return Icons.laptop_mac_rounded;
      case kPeerPlatformLinux:
        return Icons.terminal_rounded;
      case kPeerPlatformAndroid:
        return Icons.phone_android_rounded;
      default:
        return Icons.window_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: online
                ? palette.accent.withOpacity(palette.isDark ? 0.22 : 0.12)
                : palette.textMuted.withOpacity(palette.isDark ? 0.2 : 0.16),
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: Icon(
            _platformIcon(),
            size: 13,
            color: online ? palette.accent : palette.textSecondary,
          ),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: online
                  ? const Color(0xFF10B981)
                  : (palette.isDark
                      ? const Color(0xFF475569)
                      : const Color(0xFFCBD5E1)),
              border: Border.all(color: palette.sidebarBg, width: 1.2),
            ),
          ),
        ),
      ],
    );
  }
}

class _SidebarActionItem extends StatefulWidget {
  final UuPalette palette;
  final String svgIcon;
  final Color iconColor;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarActionItem({
    required this.palette,
    required this.svgIcon,
    required this.iconColor,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SidebarActionItem> createState() => _SidebarActionItemState();
}

class _SidebarActionItemState extends State<_SidebarActionItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final Color bg;
    if (widget.selected) {
      bg = p.sidebarActiveBg;
    } else if (_hovered) {
      bg = p.sidebarHoverBg;
    } else {
      bg = p.sidebarHoverBg.withAlpha(0);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          margin: const EdgeInsets.symmetric(vertical: 2),
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (widget.selected)
                Positioned(
                  left: 0,
                  top: 9,
                  bottom: 9,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 22, right: 10),
                child: Row(
                  children: [
                    UuSvgIcon(widget.svgIcon,
                        size: 16, color: widget.iconColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: widget.selected ? p.accent : p.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarFooterButton extends StatefulWidget {
  final UuPalette palette;
  final String svgIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarFooterButton({
    required this.palette,
    required this.svgIcon,
    required this.label,
    this.selected = false,
    required this.onTap,
  });

  @override
  State<_SidebarFooterButton> createState() => _SidebarFooterButtonState();
}

class _SidebarFooterButtonState extends State<_SidebarFooterButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final Color bg;
    if (widget.selected) {
      bg = p.sidebarActiveBg;
    } else if (_hovered) {
      bg = p.sidebarHoverBg;
    } else {
      bg = p.sidebarHoverBg.withAlpha(0);
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (widget.selected)
                Positioned(
                  left: 0,
                  top: 9,
                  bottom: 9,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    UuSvgIcon(
                      widget.svgIcon,
                      size: 17,
                      color: widget.selected ? p.accent : p.textPrimary,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: widget.selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: widget.selected ? p.accent : p.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class UuDeviceDetailView extends StatefulWidget {
  final Peer peer;
  final VoidCallback onOpenStartAssist;
  final VoidCallback onPeerChanged;

  const UuDeviceDetailView({
    Key? key,
    required this.peer,
    required this.onOpenStartAssist,
    required this.onPeerChanged,
  }) : super(key: key);

  @override
  State<UuDeviceDetailView> createState() => _UuDeviceDetailViewState();
}

class _UuDeviceDetailViewState extends State<UuDeviceDetailView> {
  bool _heroHovered = false;
  bool _moreHovered = false;
  bool _isFav = false;
  String? _wallpaperPath;

  @override
  void initState() {
    super.initState();
    _syncPeerState();
  }

  @override
  void didUpdateWidget(covariant UuDeviceDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peer.id != widget.peer.id) {
      _syncPeerState();
    }
  }

  // Resolve the favourite flag and preview wallpaper synchronously before the
  // first build so the page does not render twice while opening.
  void _syncPeerState() {
    _isFav = gFFI.favoritePeersModel.peers.any((e) => e.id == widget.peer.id);
    _wallpaperPath = _resolveWallpaperPath(widget.peer.id);
  }

  String? _resolveWallpaperPath(String peerId) {
    try {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (localAppData != null && localAppData.isNotEmpty) {
        final candidate =
            '$localAppData\\RustDesk\\previews\\wallpaper_$peerId.png';
        if (File(candidate).existsSync()) {
          return candidate;
        }
      }
    } catch (_) {}
    return null;
  }

  int _wallpaperDecodeWidth(BuildContext context) {
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    return (820 * dpr).round().clamp(480, 1640).toInt();
  }

  Future<void> _toggleFav() async {
    try {
      final favs = (await bind.mainGetFav()).toList();
      if (favs.contains(widget.peer.id)) {
        favs.remove(widget.peer.id);
      } else {
        favs.add(widget.peer.id);
      }
      await bind.mainStoreFav(favs: favs);
      bind.mainLoadFavPeers();
      if (mounted) {
        setState(() => _isFav = favs.contains(widget.peer.id));
        showToast(translate('Successful'));
      }
      widget.onPeerChanged();
    } catch (e) {
      debugPrint('Failed to toggle favorite: $e');
    }
  }

  Future<void> _renamePeer() async {
    final current = peerRemark(widget.peer);
    final controller = TextEditingController(text: current);
    gFFI.dialogManager.show((dialogSetState, close, ctx) {
      Future<void> submit() async {
        final newName = controller.text.trim();
        final synced = await applyPeerAlias(widget.peer, newName);
        close();
        if (mounted) setState(() {});
        widget.onPeerChanged();
        if (synced) {
          showToast(translate('Successful'));
        } else {
          showVantToast(
            _uuLabel(context, '已保存到本地，账号同步失败',
                'Saved locally; account sync failed'),
            icon: Icons.info_outline_rounded,
          );
        }
      }

      return CustomAlertDialog(
        title: Text(_uuLabel(ctx, '修改备注', 'Edit Remark')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 320),
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: _uuLabel(ctx, '备注', 'Remark'),
            ),
            onSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
      );
    });
  }

  Future<void> _removePeer() async {
    if (gFFI.userModel.isLogin) {
      try {
        await gFFI.abModel.deletePeers([widget.peer.id]);
      } catch (_) {}
    }
    try {
      final favs = (await bind.mainGetFav()).toList();
      if (favs.remove(widget.peer.id)) {
        await bind.mainStoreFav(favs: favs);
      }
    } catch (_) {}
    await bind.mainRemovePeer(id: widget.peer.id);
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    showVantToast(
      _uuLabel(context, '已删除设备', translate('Successful')),
      icon: Icons.check_circle_outline_rounded,
    );
    widget.onPeerChanged();
  }

  void _copyId() {
    Clipboard.setData(ClipboardData(text: widget.peer.id));
    showToast(translate('Copied'));
  }

  List<Color> _heroGradientColors(String seed, bool isDark) {
    final palettes = isDark
        ? const [
            [Color(0xFF1D2B4E), Color(0xFF152039), Color(0xFF1D3B56)],
            [Color(0xFF222947), Color(0xFF1B1F3A), Color(0xFF2B234A)],
            [Color(0xFF163240), Color(0xFF142434), Color(0xFF1A3A47)],
            [Color(0xFF2A243E), Color(0xFF1B1D33), Color(0xFF1E3249)],
          ]
        : const [
            [Color(0xFF2B5876), Color(0xFF3E6E9C), Color(0xFF4E89AE)],
            [Color(0xFF344E78), Color(0xFF47699E), Color(0xFF5C85B8)],
            [Color(0xFF2A5C6B), Color(0xFF3B7A8C), Color(0xFF4F93A6)],
            [Color(0xFF3F4E7A), Color(0xFF526699), Color(0xFF6B83B8)],
          ];
    var hash = 0;
    for (var i = 0; i < seed.length; i++) {
      hash = (hash * 31 + seed.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    return palettes[hash % palettes.length];
  }

  String _platformLabel(String platform) {
    if (platform.isEmpty) return 'Desktop';
    return platform;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = UuPalette(isDark);
    final peer = widget.peer;
    final displayName = peerDisplayName(peer);
    final formattedId = formatID(peer.id);
    final gradColors = _heroGradientColors(peer.id, isDark);

    return Container(
      color: p.canvasBg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: status badge + device title + more menu
                Row(
                  children: [
                    _StatusPill(online: peer.online, isDark: isDark),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Builder(
                      builder: (btnCtx) => Tooltip(
                        message: translate('More'),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onEnter: (_) => setState(() => _moreHovered = true),
                          onExit: (_) => setState(() => _moreHovered = false),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () async {
                              final box =
                                  btnCtx.findRenderObject() as RenderBox?;
                              if (box == null) return;
                              final value = await showUuPopupMenu<String>(
                                context: btnCtx,
                                anchorBox: box,
                                minWidth: 148,
                                entries: [
                                  UuMenuEntry.item(
                                    value: 'connect',
                                    label: translate('Connect'),
                                    svgIcon: 'monitor',
                                  ),
                                  UuMenuEntry.item(
                                    value: 'approval',
                                    label: translate('Request approval'),
                                    svgIcon: 'shield',
                                  ),
                                  const UuMenuEntry.divider(),
                                  UuMenuEntry.item(
                                    value: 'rename',
                                    label: _uuLabel(
                                        context, '修改备注', 'Edit Remark'),
                                    svgIcon: 'pencil',
                                  ),
                                  UuMenuEntry.item(
                                    value: 'fav',
                                    label: _isFav
                                        ? _uuLabel(
                                            context, '取消收藏', 'Unfavorite')
                                        : _uuLabel(context, '收藏设备', 'Favorite'),
                                    svgIcon: 'bookmark',
                                  ),
                                  const UuMenuEntry.divider(),
                                  UuMenuEntry.item(
                                    value: 'remove',
                                    label: translate('Remove'),
                                    svgIcon: 'trash-2',
                                    iconColor: const Color(0xFFEF4444),
                                    textColor: const Color(0xFFEF4444),
                                  ),
                                ],
                              );
                              switch (value) {
                                case 'connect':
                                  connect(context, peer.id);
                                  break;
                                case 'approval':
                                  connect(context, peer.id,
                                      loginMethod: 'request-approval');
                                  break;
                                case 'rename':
                                  await _renamePeer();
                                  break;
                                case 'fav':
                                  await _toggleFav();
                                  break;
                                case 'remove':
                                  await _removePeer();
                                  break;
                              }
                            },
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: _moreHovered
                                    ? (isDark
                                        ? Colors.white.withOpacity(0.08)
                                        : Colors.black.withOpacity(0.06))
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.more_vert_rounded,
                                size: 19,
                                color: p.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    UuHoverBox(
                      borderRadius: 8,
                      color: p.subtleBg,
                      hoverColor: p.sidebarHoverBg,
                      borderColor: p.border,
                      hoverBorderColor: p.accent.withOpacity(0.35),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      onTap: _copyId,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${_uuLabel(context, '识别码', 'ID')}  ${trimID(peer.id)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: p.textSecondary,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(width: 6),
                          UuSvgIcon('copy', size: 13, color: p.textMuted),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                Obx(() {
                  final isControlling =
                      rustDeskWinManager.isControllingPeer(peer.id);
                  if (!isControlling) return const SizedBox.shrink();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF102A22)
                          : const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF10B981).withOpacity(0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF10B981),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _uuLabel(context, '正在控制此设备',
                                'Currently controlling this device'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFF6EE7B7)
                                  : const Color(0xFF047857),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        UuHoverBox(
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          borderRadius: 7,
                          color: const Color(0xFFEF4444).withOpacity(0.12),
                          hoverColor: const Color(0xFFEF4444).withOpacity(0.22),
                          borderColor:
                              const Color(0xFFEF4444).withOpacity(0.32),
                          alignment: Alignment.center,
                          onTap: () async {
                            await rustDeskWinManager
                                .closeRemoteSession(peer.id);
                            showVantToast(
                              _uuLabel(context, '已断开远程连接', 'Disconnected'),
                              icon: Icons.link_off_rounded,
                            );
                          },
                          child: Text(
                            _uuLabel(context, '断开连接', translate('Disconnect')),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),

                // Hero Preview Card (UU Remote signature card)
                Container(
                  decoration: BoxDecoration(
                    color: p.cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border, width: 1),
                    boxShadow: isDark
                        ? null
                        : [
                            BoxShadow(
                              color:
                                  const Color(0xFF0F172A).withOpacity(0.05),
                              blurRadius: 20,
                              offset: const Offset(0, 6),
                            ),
                          ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      // Visual preview banner
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        onEnter: (_) => setState(() => _heroHovered = true),
                        onExit: (_) => setState(() => _heroHovered = false),
                        child: GestureDetector(
                          onTap: () => connect(context, peer.id),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            height: 256,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: gradColors,
                              ),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (_wallpaperPath != null)
                                  Image.file(
                                    File(_wallpaperPath!),
                                    fit: BoxFit.cover,
                                    cacheWidth: _wallpaperDecodeWidth(context),
                                    gaplessPlayback: true,
                                    errorBuilder: (_, __, ___) =>
                                        const SizedBox.shrink(),
                                  ),
                                if (_wallpaperPath != null)
                                  Container(
                                    color: Colors.black.withOpacity(0.28),
                                  ),
                                // Subtle ambient geometric accents when no wallpaper
                                if (_wallpaperPath == null) ...[
                                  Positioned(
                                    right: -40,
                                    top: -40,
                                    child: Container(
                                      width: 220,
                                      height: 220,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.white.withOpacity(0.06),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: -30,
                                    bottom: -60,
                                    child: Container(
                                      width: 200,
                                      height: 200,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.white.withOpacity(0.05),
                                      ),
                                    ),
                                  ),
                                ],
                                // Top-left platform badge
                                Positioned(
                                  top: 16,
                                  left: 18,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withOpacity(0.22),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: getPlatformImage(peer.platform,
                                              size: 15),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          _platformLabel(peer.platform),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.white,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                // Center device summary + Connect button
                                Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (peer.username.isNotEmpty ||
                                          peer.hostname.isNotEmpty)
                                        Text(
                                          '${peer.username}${peer.username.isNotEmpty && peer.hostname.isNotEmpty ? ' @ ' : ''}${peer.hostname}',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color:
                                                Colors.white.withOpacity(0.85),
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      const SizedBox(height: 14),
                                      Obx(() {
                                        final isControlling = rustDeskWinManager
                                            .isControllingPeer(peer.id);
                                        return AnimatedScale(
                                          scale: _heroHovered ? 1.04 : 1.0,
                                          duration:
                                              const Duration(milliseconds: 150),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 26, vertical: 11),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withOpacity(
                                                  _heroHovered ? 0.98 : 0.92),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withOpacity(0.18),
                                                  blurRadius: 16,
                                                  offset: const Offset(0, 6),
                                                ),
                                              ],
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (isControlling)
                                                  Container(
                                                    width: 9,
                                                    height: 9,
                                                    decoration:
                                                        const BoxDecoration(
                                                      shape: BoxShape.circle,
                                                      color: Color(0xFF10B981),
                                                    ),
                                                  )
                                                else
                                                  Icon(
                                                    Icons
                                                        .desktop_windows_rounded,
                                                    size: 18,
                                                    color: p.accent,
                                                  ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  isControlling
                                                      ? _uuLabel(
                                                          context,
                                                          '正在控制此设备 · 点击进入',
                                                          'Controlling · Enter Window',
                                                        )
                                                      : _uuLabel(
                                                          context,
                                                          '进入远程桌面',
                                                          translate('Connect')),
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w600,
                                                    color: isControlling
                                                        ? const Color(0xFF047857)
                                                        : const Color(0xFF0F172A),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Segmented bottom action bar
                      Container(
                        height: 54,
                        decoration: BoxDecoration(
                          color: p.cardBg,
                          border: Border(
                            top: BorderSide(color: p.divider, width: 1),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _CardActionSegment(
                                palette: p,
                                icon: Icons.folder_copy_outlined,
                                label: _uuLabel(context, '文件传输',
                                    translate('Transfer file')),
                                onTap: () => connect(context, peer.id,
                                    isFileTransfer: true),
                              ),
                            ),
                            if (!isViewCameraMenuHidden()) ...[
                              _VerticalHairline(color: p.divider),
                              Expanded(
                                child: _CardActionSegment(
                                  palette: p,
                                  icon: Icons.ondemand_video_outlined,
                                  label: _uuLabel(context, '查看摄像头',
                                      translate('View camera')),
                                  onTap: () => connect(context, peer.id,
                                      isViewCamera: true),
                                ),
                              ),
                            ],
                            if (!isTerminalMenuHidden()) ...[
                              _VerticalHairline(color: p.divider),
                              Expanded(
                                child: _CardActionSegment(
                                  palette: p,
                                  icon: Icons.terminal_rounded,
                                  label: _uuLabel(
                                      context, '终端', translate('Terminal')),
                                  onTap: () => connect(context, peer.id,
                                      isTerminal: true),
                                ),
                              ),
                            ],
                            if (isDesktop && !isTcpTunnelingMenuHidden()) ...[
                              _VerticalHairline(color: p.divider),
                              Expanded(
                                child: _CardActionSegment(
                                  palette: p,
                                  icon: Icons.lan_outlined,
                                  label: _uuLabel(context, '端口映射',
                                      translate('TCP tunneling')),
                                  onTap: () => connect(context, peer.id,
                                      isTcpTunneling: true),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // Quick Launch section (matching "快速启动" in UU Remote)
                Text(
                  _uuLabel(context, '快速启动', 'Quick Actions'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: p.subtleBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: p.border,
                      width: 1,
                    ),
                  ),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _QuickLaunchTile(
                        palette: p,
                        icon: Icons.verified_user_outlined,
                        label: translate('Request approval'),
                        onTap: () => connect(context, peer.id,
                            loginMethod: 'request-approval'),
                      ),
                      _QuickLaunchTile(
                        palette: p,
                        icon: _isFav
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        label: _isFav
                            ? _uuLabel(context, '已收藏', 'Favorited')
                            : _uuLabel(context, '收藏设备', 'Favorite'),
                        highlight: _isFav,
                        onTap: _toggleFav,
                      ),
                      _QuickLaunchTile(
                        palette: p,
                        icon: Icons.edit_outlined,
                        label: _uuLabel(context, '修改备注', 'Edit Remark'),
                        onTap: _renamePeer,
                      ),
                      _QuickLaunchTile(
                        palette: p,
                        icon: Icons.add_circle_outline_rounded,
                        label: _uuLabel(context, '连接新设备', 'New Connection'),
                        onTap: widget.onOpenStartAssist,
                      ),
                    ],
                  ),
                ),
                if (peer.note.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: p.subtleBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: Text(
                      peer.note,
                      style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final bool online;
  final bool isDark;
  final bool compact;

  const _StatusPill({
    required this.online,
    required this.isDark,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = online
        ? (isDark
            ? const Color(0xFF10B981).withOpacity(0.22)
            : const Color(0xFFDCFCE7))
        : (isDark
            ? const Color(0xFF334155).withOpacity(0.75)
            : const Color(0xFFE5E7EB));
    final borderColor = online
        ? (isDark
            ? const Color(0xFF34D399).withOpacity(0.45)
            : const Color(0xFF86EFAC))
        : (isDark
            ? const Color(0xFF475569)
            : const Color(0xFFD1D5DB));
    final fg = online
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF15803D))
        : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF4B5563));
    final dotColor = online
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF16A34A))
        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF9CA3AF));

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 11,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 5.5 : 6.5,
            height: compact ? 5.5 : 6.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
            ),
          ),
          SizedBox(width: compact ? 4.5 : 5.5),
          Text(
            online
                ? _uuLabel(context, '在线', 'Online')
                : _uuLabel(context, '离线', 'Offline'),
            style: TextStyle(
              fontSize: compact ? 11 : 12.5,
              fontWeight: FontWeight.w600,
              color: fg,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _VerticalHairline extends StatelessWidget {
  final Color color;

  const _VerticalHairline({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      color: color,
    );
  }
}

class _CardActionSegment extends StatefulWidget {
  final UuPalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _CardActionSegment({
    required this.palette,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_CardActionSegment> createState() => _CardActionSegmentState();
}

class _CardActionSegmentState extends State<_CardActionSegment> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 54,
          color: _hovered ? p.subtleBg : Colors.transparent,
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 16,
                color: _hovered ? p.accent : p.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: _hovered ? p.textPrimary : p.textSecondary,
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

class _QuickLaunchTile extends StatefulWidget {
  final UuPalette palette;
  final IconData icon;
  final String label;
  final bool highlight;
  final VoidCallback onTap;

  const _QuickLaunchTile({
    required this.palette,
    required this.icon,
    required this.label,
    this.highlight = false,
    required this.onTap,
  });

  @override
  State<_QuickLaunchTile> createState() => _QuickLaunchTileState();
}

class _QuickLaunchTileState extends State<_QuickLaunchTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _hovered ? p.cardBg : p.cardBg.withOpacity(0.75),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered ? p.accent.withOpacity(0.45) : p.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 16,
                color: widget.highlight
                    ? const Color(0xFFF59E0B)
                    : (_hovered ? p.accent : p.textSecondary),
              ),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: p.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool _isMobilePlatform(String platform) {
  final lower = platform.toLowerCase();
  return lower.contains('android') || lower.contains('ios');
}

IconData _devicePlatformIcon(String platform) {
  final lower = platform.toLowerCase();
  if (lower.contains('mac')) return Icons.laptop_mac_rounded;
  if (lower.contains('linux')) return Icons.terminal_rounded;
  if (lower.contains('android')) return Icons.android_rounded;
  if (lower.contains('ios')) return Icons.phone_iphone_rounded;
  return Icons.window_rounded;
}

class UuAllDevicesView extends StatefulWidget {
  final bool isLoggedIn;
  final List<Peer> devices;
  final bool Function(Peer)? isLocalDevice;
  final bool isLoading;
  final VoidCallback onRefresh;
  final ValueChanged<Peer> onSelectDevice;
  final ValueChanged<Peer> onConnectDevice;
  final VoidCallback onPeerChanged;

  const UuAllDevicesView({
    Key? key,
    required this.isLoggedIn,
    required this.devices,
    this.isLocalDevice,
    required this.isLoading,
    required this.onRefresh,
    required this.onSelectDevice,
    required this.onConnectDevice,
    required this.onPeerChanged,
  }) : super(key: key);

  @override
  State<UuAllDevicesView> createState() => _UuAllDevicesViewState();
}

class _UuAllDevicesViewState extends State<UuAllDevicesView> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _computersExpanded = true;
  bool _mobileExpanded = true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Peer> _filteredPeers() {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return widget.devices;
    return widget.devices.where((peer) {
      return peer.id.toLowerCase().contains(q) ||
          peer.alias.toLowerCase().contains(q) ||
          peer.hostname.toLowerCase().contains(q) ||
          peer.username.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = UuPalette(isDark);
    final filtered = _filteredPeers();
    final computers =
        filtered.where((d) => !_isMobilePlatform(d.platform)).toList();
    final mobiles =
        filtered.where((d) => _isMobilePlatform(d.platform)).toList();

    return Container(
      color: p.canvasBg,
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _uuLabel(context, '全部设备', 'All Devices'),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const Spacer(),
              if (widget.isLoggedIn) ...[
                _UuSearchField(
                  palette: p,
                  controller: _searchController,
                  hintText: _uuLabel(
                      context, '搜索设备名或识别码', 'Search device or ID'),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
                const SizedBox(width: 8),
                _UuIconActionButton(
                  palette: p,
                  tooltip: _uuLabel(context, '刷新', 'Refresh'),
                  icon: Icons.refresh_rounded,
                  spinning: widget.isLoading,
                  onTap: widget.onRefresh,
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: !widget.isLoggedIn
                ? _buildLoginPrompt(context, p)
                : (filtered.isEmpty
                    ? _buildEmptyState(context, p)
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          if (computers.isNotEmpty) ...[
                            _UuDeviceGroupHeader(
                              palette: p,
                              title: _uuLabel(context, '电脑', 'Computers'),
                              count: computers.length,
                              expanded: _computersExpanded,
                              onTap: () => setState(() =>
                                  _computersExpanded = !_computersExpanded),
                            ),
                            if (_computersExpanded) ...[
                              const SizedBox(height: 8),
                              for (final peer in computers)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _UuDeviceListRow(
                                    palette: p,
                                    peer: peer,
                                    isLocal:
                                        widget.isLocalDevice?.call(peer) ??
                                            false,
                                    allowRemove: true,
                                    onTap: () => widget.onSelectDevice(peer),
                                    onDoubleTap: () =>
                                        widget.onConnectDevice(peer),
                                    onPeerChanged: widget.onPeerChanged,
                                  ),
                                ),
                            ],
                          ],
                          if (mobiles.isNotEmpty) ...[
                            if (computers.isNotEmpty)
                              const SizedBox(height: 14),
                            _UuDeviceGroupHeader(
                              palette: p,
                              title: _uuLabel(
                                  context, '手机/平板', 'Phones / Tablets'),
                              count: mobiles.length,
                              expanded: _mobileExpanded,
                              onTap: () => setState(
                                  () => _mobileExpanded = !_mobileExpanded),
                            ),
                            if (_mobileExpanded) ...[
                              const SizedBox(height: 8),
                              for (final peer in mobiles)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _UuDeviceListRow(
                                    palette: p,
                                    peer: peer,
                                    isLocal:
                                        widget.isLocalDevice?.call(peer) ??
                                            false,
                                    allowRemove: true,
                                    onTap: () => widget.onSelectDevice(peer),
                                    onDoubleTap: () =>
                                        widget.onConnectDevice(peer),
                                    onPeerChanged: widget.onPeerChanged,
                                  ),
                                ),
                            ],
                          ],
                        ],
                      )),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginPrompt(BuildContext context, UuPalette p) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 34),
        decoration: BoxDecoration(
          color: p.cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: p.accent.withOpacity(0.1),
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.devices_rounded, size: 26, color: p.accent),
            ),
            const SizedBox(height: 16),
            Text(
              _uuLabel(context, '登录账号查看全部设备', 'Sign in to view your devices'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _uuLabel(
                context,
                '登录后即可同步并管理你账号下的所有电脑与移动设备',
                'Sign in to sync and manage devices linked to your account.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: p.textSecondary,
                height: 1.5,
              ),
            ),
            if (!bind.isDisableAccount()) ...[
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                onPressed: () => loginDialog(),
                child: Text(
                  _uuLabel(context, '立即登录', translate('Login')),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, UuPalette p) {
    final isSearching = _searchQuery.trim().isNotEmpty;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: p.subtleBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.border),
            ),
            alignment: Alignment.center,
            child: Icon(
              isSearching
                  ? Icons.search_off_rounded
                  : Icons.devices_other_rounded,
              size: 24,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            isSearching
                ? _uuLabel(context, '未找到匹配的设备', 'No matching devices')
                : _uuLabel(
                    context, '当前账号下暂无其他设备', 'No other devices on this account'),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isSearching
                ? _uuLabel(context, '请尝试其他关键词', 'Try a different keyword')
                : _uuLabel(
                    context,
                    '在其他设备上登录同一账号后将自动出现在这里',
                    'Sign in with the same account on another device to see it here.',
                  ),
            style: TextStyle(fontSize: 13, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}

class UuPeerListView extends StatefulWidget {
  final String title;
  final String subtitle;
  final String emptyTitle;
  final String emptySubtitle;
  final IconData emptyIcon;
  final List<Peer> peers;
  final bool showRefresh;
  final bool allowRemove;
  final bool isFavoritesPage;
  final VoidCallback? onRefresh;
  final ValueChanged<Peer> onSelectDevice;
  final ValueChanged<Peer> onConnectDevice;
  final VoidCallback onPeerChanged;

  const UuPeerListView({
    Key? key,
    required this.title,
    required this.subtitle,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.emptyIcon,
    required this.peers,
    this.showRefresh = false,
    this.allowRemove = false,
    this.isFavoritesPage = false,
    this.onRefresh,
    required this.onSelectDevice,
    required this.onConnectDevice,
    required this.onPeerChanged,
  }) : super(key: key);

  @override
  State<UuPeerListView> createState() => _UuPeerListViewState();
}

class _UuPeerListViewState extends State<UuPeerListView> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Peer> _filteredPeers() {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return widget.peers;
    return widget.peers.where((peer) {
      return peer.id.toLowerCase().contains(q) ||
          peer.alias.toLowerCase().contains(q) ||
          peer.hostname.toLowerCase().contains(q) ||
          peer.username.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = UuPalette(isDark);
    final filtered = _filteredPeers();

    return Container(
      color: p.canvasBg,
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.subtitle,
                      style: TextStyle(fontSize: 13, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
              _UuSearchField(
                palette: p,
                controller: _searchController,
                hintText: _uuLabel(
                    context, '搜索设备名或识别码', 'Search device or ID'),
                onChanged: (v) => setState(() => _searchQuery = v),
              ),
              if (widget.showRefresh && widget.onRefresh != null) ...[
                const SizedBox(width: 8),
                _UuIconActionButton(
                  palette: p,
                  tooltip: _uuLabel(context, '刷新扫描', 'Refresh'),
                  icon: Icons.refresh_rounded,
                  onTap: widget.onRefresh!,
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: p.subtleBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: p.border),
                          ),
                          alignment: Alignment.center,
                          child: Icon(widget.emptyIcon,
                              size: 24, color: p.textMuted),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _searchQuery.trim().isNotEmpty
                              ? _uuLabel(
                                  context, '未找到匹配的设备', 'No matching devices')
                              : widget.emptyTitle,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _searchQuery.trim().isNotEmpty
                              ? _uuLabel(context, '请尝试其他关键词',
                                  'Try a different keyword')
                              : widget.emptySubtitle,
                          style: TextStyle(
                            fontSize: 13,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, index) {
                      final peer = filtered[index];
                      return _UuDeviceListRow(
                        palette: p,
                        peer: peer,
                        allowRemove: widget.allowRemove,
                        isFavoritesPage: widget.isFavoritesPage,
                        onTap: () => widget.onSelectDevice(peer),
                        onDoubleTap: () => widget.onConnectDevice(peer),
                        onPeerChanged: widget.onPeerChanged,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _UuDeviceGroupHeader extends StatefulWidget {
  final UuPalette palette;
  final String title;
  final int count;
  final bool expanded;
  final VoidCallback onTap;

  const _UuDeviceGroupHeader({
    required this.palette,
    required this.title,
    required this.count,
    required this.expanded,
    required this.onTap,
  });

  @override
  State<_UuDeviceGroupHeader> createState() => _UuDeviceGroupHeaderState();
}

class _UuDeviceGroupHeaderState extends State<_UuDeviceGroupHeader> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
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
              Icon(
                widget.expanded
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: 18,
                color: _hovered ? p.textPrimary : p.textSecondary,
              ),
              const SizedBox(width: 4),
              Text(
                '${widget.title} ${widget.count}',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: _hovered ? p.textPrimary : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UuDeviceListRow extends StatefulWidget {
  final UuPalette palette;
  final Peer peer;
  final bool isLocal;
  final bool allowRemove;
  final bool isFavoritesPage;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onPeerChanged;

  const _UuDeviceListRow({
    required this.palette,
    required this.peer,
    this.isLocal = false,
    this.allowRemove = false,
    this.isFavoritesPage = false,
    required this.onTap,
    required this.onDoubleTap,
    required this.onPeerChanged,
  });

  @override
  State<_UuDeviceListRow> createState() => _UuDeviceListRowState();
}

class _UuDeviceListRowState extends State<_UuDeviceListRow> {
  bool _hovered = false;
  DateTime? _lastTapAt;

  // See _SidebarDeviceItemState._handleTap: avoid the double-tap timeout
  // delaying the single click that opens the device detail view.
  void _handleTap() {
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 300)) {
      _lastTapAt = null;
      widget.onDoubleTap();
    } else {
      _lastTapAt = now;
      widget.onTap();
    }
  }

  Future<void> _renamePeer() async {
    final current = peerRemark(widget.peer);
    final controller = TextEditingController(text: current);
    gFFI.dialogManager.show((dialogSetState, close, ctx) {
      Future<void> submit() async {
        final newName = controller.text.trim();
        final synced = await applyPeerAlias(widget.peer, newName);
        close();
        if (mounted) setState(() {});
        widget.onPeerChanged();
        if (synced) {
          showToast(translate('Successful'));
        } else {
          showVantToast(
            _uuLabel(context, '已保存到本地，账号同步失败',
                'Saved locally; account sync failed'),
            icon: Icons.info_outline_rounded,
          );
        }
      }

      return CustomAlertDialog(
        title: Text(_uuLabel(ctx, '修改备注', 'Edit Remark')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 320),
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(hintText: _uuLabel(ctx, '备注', 'Remark')),
            onSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
      );
    });
  }

  Future<void> _toggleFav() async {
    try {
      final favs = (await bind.mainGetFav()).toList();
      if (favs.contains(widget.peer.id)) {
        favs.remove(widget.peer.id);
      } else {
        favs.add(widget.peer.id);
      }
      await bind.mainStoreFav(favs: favs);
      bind.mainLoadFavPeers();
      showToast(translate('Successful'));
      widget.onPeerChanged();
    } catch (_) {}
  }

  Future<void> _removePeer() async {
    if (widget.isFavoritesPage) {
      final favs = (await bind.mainGetFav()).toList();
      favs.remove(widget.peer.id);
      await bind.mainStoreFav(favs: favs);
      bind.mainLoadFavPeers();
    } else {
      if (gFFI.userModel.isLogin) {
        try {
          await gFFI.abModel.deletePeers([widget.peer.id]);
        } catch (_) {}
      }
      try {
        final favs = (await bind.mainGetFav()).toList();
        if (favs.remove(widget.peer.id)) {
          await bind.mainStoreFav(favs: favs);
        }
      } catch (_) {}
      await bind.mainRemovePeer(id: widget.peer.id);
      bind.mainLoadRecentPeers();
      bind.mainLoadFavPeers();
    }
    showVantToast(
      _uuLabel(context, '已删除设备', translate('Successful')),
      icon: Icons.check_circle_outline_rounded,
    );
    widget.onPeerChanged();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final peer = widget.peer;
    final isLocal = widget.isLocal;
    final deviceName = peerDeviceName(peer, isLocal: isLocal);
    final remark = peerRemark(peer);
    final isFav = gFFI.favoritePeersModel.peers.any((e) => e.id == peer.id);
    final formattedId = formatID(peer.id);
    final showSubtitle = deviceName != formattedId;

    return MouseRegion(
      cursor: isLocal ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        if (!isLocal) warmPeerWallpaperPreview(context, widget.peer.id);
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: isLocal ? null : _handleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: _hovered
                ? (p.isDark ? const Color(0xFF1D2433) : const Color(0xFFF8FAFF))
                : p.cardBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered && !isLocal
                  ? p.accent.withOpacity(0.35)
                  : p.border,
            ),
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (peer.online || isLocal)
                          ? p.accent
                          : (p.isDark
                              ? const Color(0xFF2B3447)
                              : const Color(0xFFB6C2D2)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      _devicePlatformIcon(peer.platform),
                      size: 19,
                      color: Colors.white,
                    ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (peer.online || isLocal)
                            ? const Color(0xFF10B981)
                            : (p.isDark
                                ? const Color(0xFF475569)
                                : const Color(0xFFCBD5E1)),
                        border: Border.all(color: p.cardBg, width: 1.5),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _StatusPill(
                          online: peer.online || isLocal,
                          isDark: p.isDark,
                          compact: true,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            deviceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (isLocal) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.accent.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              _uuLabel(context, '本机', 'This Device'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: p.accent,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (showSubtitle) ...[
                      const SizedBox(height: 2),
                      Text(
                        formattedId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_hovered && !isLocal) ...[
                _UuConnectRowButton(
                  palette: p,
                  label: translate('Connect'),
                  onTap: widget.onDoubleTap,
                ),
                const SizedBox(width: 10),
              ] else if (remark.isNotEmpty) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    remark,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Builder(
                builder: (btnCtx) => Tooltip(
                  message: _uuLabel(context, '更多操作', translate('More')),
                  child: UuHoverBox(
                    width: 28,
                    height: 28,
                    borderRadius: 6,
                    alignment: Alignment.center,
                    onTap: () async {
                      final box = btnCtx.findRenderObject() as RenderBox?;
                      if (box == null) return;
                      final value = await showUuPopupMenu<String>(
                        context: btnCtx,
                        anchorBox: box,
                        alignRight: true,
                        minWidth: 140,
                        entries: [
                          if (!isLocal) ...[
                            UuMenuEntry.item(
                              value: 'connect',
                              label: translate('Connect'),
                              svgIcon: 'monitor',
                            ),
                            UuMenuEntry.item(
                              value: 'file',
                              label: translate('Transfer file'),
                              svgIcon: 'folder',
                            ),
                          ],
                          UuMenuEntry.item(
                            value: 'copy',
                            label: _uuLabel(context, '复制识别码', 'Copy ID'),
                            svgIcon: 'copy',
                          ),
                          UuMenuEntry.item(
                            value: 'rename',
                            label: _uuLabel(
                                context, '修改备注', 'Edit Remark'),
                            svgIcon: 'pencil',
                          ),
                          if (!isLocal)
                            UuMenuEntry.item(
                              value: 'fav',
                              label: isFav
                                  ? _uuLabel(context, '取消收藏', 'Unfavorite')
                                  : _uuLabel(context, '收藏设备', 'Favorite'),
                              svgIcon: 'bookmark',
                            ),
                          if (widget.allowRemove && !isLocal) ...[
                            const UuMenuEntry.divider(),
                            UuMenuEntry.item(
                              value: 'remove',
                              label: _uuLabel(context, '删除设备', translate('Remove')),
                              svgIcon: 'trash-2',
                              iconColor: const Color(0xFFEF4444),
                              textColor: const Color(0xFFEF4444),
                            ),
                          ],
                        ],
                      );
                      switch (value) {
                        case 'connect':
                          widget.onDoubleTap();
                          break;
                        case 'file':
                          connect(context, peer.id, isFileTransfer: true);
                          break;
                        case 'copy':
                          Clipboard.setData(ClipboardData(text: peer.id));
                          showToast(translate('Copied'));
                          break;
                        case 'rename':
                          await _renamePeer();
                          break;
                        case 'fav':
                          await _toggleFav();
                          break;
                        case 'remove':
                          await _removePeer();
                          break;
                      }
                    },
                    child: UuSvgIcon(
                      'info',
                      size: 16,
                      color: p.textSecondary,
                    ),
                  ),
                ),
              ),
              if (!isLocal) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: p.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UuConnectRowButton extends StatefulWidget {
  final UuPalette palette;
  final String label;
  final VoidCallback onTap;

  const _UuConnectRowButton({
    required this.palette,
    required this.label,
    required this.onTap,
  });

  @override
  State<_UuConnectRowButton> createState() => _UuConnectRowButtonState();
}

class _UuConnectRowButtonState extends State<_UuConnectRowButton> {
  bool _btnHovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final startColor = _btnHovered
        ? (p.isDark ? const Color(0xFF4F8FF7) : const Color(0xFF1D4ED8))
        : p.accent;
    final endColor = _btnHovered
        ? (p.isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB))
        : (p.isDark ? const Color(0xFF2563EB) : const Color(0xFF3B82F6));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _btnHovered = true),
      onExit: (_) => setState(() => _btnHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [startColor, endColor],
            ),
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: p.accent.withOpacity(_btnHovered ? 0.36 : 0.22),
                blurRadius: _btnHovered ? 10 : 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.desktop_windows_rounded,
                size: 13.5,
                color: Colors.white,
              ),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UuSearchField extends StatelessWidget {
  final UuPalette palette;
  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;

  const _UuSearchField({
    required this.palette,
    required this.controller,
    required this.hintText,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      width: 210,
      height: 34,
      decoration: BoxDecoration(
        color: p.subtleBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          UuSvgIcon('search', size: 15, color: p.textMuted),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: TextStyle(fontSize: 13, color: p.textPrimary),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(fontSize: 12.5, color: p.textMuted),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UuIconActionButton extends StatefulWidget {
  final UuPalette palette;
  final String tooltip;
  final IconData icon;
  final bool spinning;
  final VoidCallback onTap;

  const _UuIconActionButton({
    required this.palette,
    required this.tooltip,
    required this.icon,
    this.spinning = false,
    required this.onTap,
  });

  @override
  State<_UuIconActionButton> createState() => _UuIconActionButtonState();
}

class _UuIconActionButtonState extends State<_UuIconActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _hovered ? p.sidebarHoverBg : p.subtleBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.border),
            ),
            alignment: Alignment.center,
            child: widget.spinning
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: p.accent,
                    ),
                  )
                : UuSvgIcon('refresh-cw', size: 15, color: p.textSecondary),
          ),
        ),
      ),
    );
  }
}
