import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/releasehub_updater.dart';
import 'package:flutter_hbb/common/widgets/uu_popup_menu.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/desktop/widgets/uu_account_and_lock.dart';
import 'package:flutter_hbb/desktop/widgets/uu_desktop_home_widgets.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import '../../common/shared_state.dart';

class DesktopTabPage extends StatefulWidget {
  const DesktopTabPage({Key? key}) : super(key: key);

  @override
  State<DesktopTabPage> createState() => _DesktopTabPageState();

  static void onAddSetting(
      {SettingsTabKey initialPage = SettingsTabKey.general}) {
    try {
      if (!bind.isIncomingOnly() &&
          ConnectionPage.openSettingsInPane != null) {
        if (Get.isRegistered<DesktopTabController>()) {
          Get.find<DesktopTabController>().jumpToByKey(kTabLabelHomePage);
        }
        ConnectionPage.openSettingsInPane!(initialPage);
        return;
      }
      DesktopTabController tabController = Get.find<DesktopTabController>();
      tabController.add(TabInfo(
          key: kTabLabelSettingPage,
          label: kTabLabelSettingPage,
          selectedIcon: Icons.build_sharp,
          unselectedIcon: Icons.build_outlined,
          page: DesktopSettingPage(
            key: const ValueKey(kTabLabelSettingPage),
            initialTabkey: initialPage,
          )));
    } catch (e) {
      debugPrintStack(label: '$e');
    }
  }
}

class _DesktopTabPageState extends State<DesktopTabPage> {
  final tabController = DesktopTabController(tabType: DesktopTabType.main);
  bool _checkingUpdate = false;
  Timer? _trayActionTimer;

  _DesktopTabPageState() {
    RemoteCountState.init();
    Get.put<DesktopTabController>(tabController);
    tabController.add(TabInfo(
        key: kTabLabelHomePage,
        label: kTabLabelHomePage,
        selectedIcon: Icons.home_sharp,
        unselectedIcon: Icons.home_outlined,
        closable: false,
        page: DesktopHomePage(
          key: const ValueKey(kTabLabelHomePage),
        )));
    if (bind.isIncomingOnly()) {
      tabController.onSelected = (key) {
        if (key == kTabLabelHomePage) {
          windowManager.setSize(getIncomingOnlyHomeSize());
          setResizable(false);
        } else {
          windowManager.setSize(getIncomingOnlySettingsSize());
          setResizable(true);
        }
      };
    }
  }

  @override
  void initState() {
    super.initState();
    ClientLockController.ensureInit();
    ReleaseHubUpdater.cleanUpdateCache();
    ReleaseHubUpdater.checkUpdate();
    if (isWindows) {
      _trayActionTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
        _pollTrayAction();
      });
    }
  }

  @override
  void dispose() {
    _trayActionTimer?.cancel();
    Get.delete<DesktopTabController>();
    super.dispose();
  }

  Future<void> _pollTrayAction() async {
    if (!mounted) return;
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) return;
    final flag = File('$localAppData\\RustDesk\\tray_action.flag');
    if (!await flag.exists()) return;
    try {
      final action = (await flag.readAsString()).trim();
      await flag.delete();
      if (!mounted) return;
      if (action == 'check_update') {
        await windowManager.show();
        await windowManager.focus();
        await _handleCheckUpdate(context);
      } else if (action == 'help') {
        await windowManager.show();
        await windowManager.focus();
        DesktopSettingPage.switch2page(SettingsTabKey.about);
      } else if (action == 'toggle_lock') {
        await _toggleSecurityLock(context);
      }
    } catch (_) {}
  }

  bool _isZh(BuildContext context) {
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
    if (lang.toLowerCase().startsWith('zh')) return true;
    final opt = bind.mainGetLocalOption(key: 'lang').toLowerCase();
    return opt.startsWith('zh') || opt.isEmpty;
  }

  Future<void> _handleCheckUpdate(BuildContext context) async {
    if (_checkingUpdate) return;
    _checkingUpdate = true;
    final isZh = _isZh(context);
    showVantToast(
      isZh ? '正在检查更新...' : 'Checking for updates...',
      loading: true,
      timeout: null,
    );
    try {
      final info = await ReleaseHubUpdater.checkUpdate(force: true);
      if (!mounted) return;
      if (info == null) {
        showVantToast(
          isZh ? '当前已是最新版本' : 'Already up to date',
          icon: Icons.check_circle_outline_rounded,
        );
      } else {
        dismissVantToast();
        await showUuUpdateDialog(context, info);
      }
    } catch (_) {
      dismissVantToast();
    } finally {
      _checkingUpdate = false;
    }
  }

  Widget _buildTitleBarHoverPill({
    required BuildContext context,
    required Widget child,
    VoidCallback? onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverBg = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.06);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          hoverColor: hoverBg,
          splashColor: hoverBg,
          highlightColor: Colors.transparent,
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateBadgeButton(BuildContext context) {
    return Obx(() {
      final info = ReleaseHubUpdater.latestUpdate.value;
      if (info == null) {
        return const SizedBox.shrink();
      }
      return Tooltip(
        message: '发现新版本 v${info.latestVersion}',
        child: _buildTitleBarHoverPill(
          context: context,
          onTap: () => showUuUpdateDialog(context, info),
          child: Container(
            width: 18,
            height: 18,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF22C55E),
            ),
            child: const Icon(
              Icons.arrow_upward_rounded,
              size: 12.5,
              color: Colors.white,
            ),
          ),
        ),
      );
    });
  }

  Future<void> _toggleSecurityLock(BuildContext context) async {
    final isZh = _isZh(context);
    ClientLockController.ensureInit();
    if (ClientLockController.locked.value) {
      await showUnlockClientDialog(context);
      return;
    }
    if (!ClientLockController.hasPassword.value) {
      await showSetClientLockPasswordDialog(context, lockAfterSave: true);
      return;
    }
    await ClientLockController.lock();
    showVantToast(
      isZh ? '客户端已锁定' : 'Client locked',
      icon: Icons.lock_outline_rounded,
    );
  }

  Widget _buildAccountButton(BuildContext context) {
    if (bind.isDisableAccount()) {
      return const SizedBox.shrink();
    }
    final isZh = _isZh(context);
    final iconColor = Theme.of(context).iconTheme.color;

    return Obx(() {
      final userName = gFFI.userModel.userName.value;
      final loggedIn = userName.isNotEmpty;
      final displayAccount = loggedIn
          ? gFFI.userModel.accountLabelWithHandle
          : (isZh ? '账号登录' : translate('Account'));

      return Builder(
        builder: (btnCtx) => Tooltip(
          message: displayAccount,
          child: _TitleBarPopupTrigger(
            onTap: () async {
              final box = btnCtx.findRenderObject() as RenderBox?;
              if (box == null) return;
              await showUuAccountCardPopover(
                context: btnCtx,
                anchorBox: box,
              );
            },
            child: UuSvgIcon(
              loggedIn ? 'user-round-check' : 'user-round',
              size: 17.5,
              color: loggedIn ? MyTheme.accent : iconColor?.withOpacity(0.85),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildQuickMenuButton(BuildContext context) {
    final isZh = _isZh(context);
    final iconColor = Theme.of(context).iconTheme.color;

    return Builder(
      builder: (btnCtx) => Tooltip(
        message: isZh ? '快捷菜单' : translate('More'),
        child: _TitleBarPopupTrigger(
          onTap: () async {
            final box = btnCtx.findRenderObject() as RenderBox?;
            if (box == null) return;
            ClientLockController.ensureInit();
            final selected = await showUuPopupMenu<String>(
              context: btnCtx,
              anchorBox: box,
              alignRight: true,
              minWidth: 136,
              entries: [
                UuMenuEntry.item(
                  value: 'lock',
                  label: isZh ? '安全锁定' : 'Security Lock',
                  svgIcon: 'lock',
                ),
                if (!bind.isDisableSettings())
                  UuMenuEntry.item(
                    value: 'about',
                    label: translate('About'),
                    svgIcon: 'info',
                  ),
                const UuMenuEntry.divider(),
                UuMenuEntry.item(
                  value: 'update',
                  label: isZh ? '检查更新' : 'Check for Updates',
                  svgIcon: 'download',
                ),
              ],
            );
            switch (selected) {
              case 'lock':
                await _toggleSecurityLock(context);
                break;
              case 'about':
                DesktopSettingPage.switch2page(SettingsTabKey.about);
                break;
              case 'update':
                await _handleCheckUpdate(context);
                break;
            }
          },
          child: UuSvgIcon(
            'menu',
            size: 16,
            color: iconColor?.withOpacity(0.85),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ClientLockController.ensureInit();
    final tabWidget = Obx(() {
      final isClientLocked = ClientLockController.locked.value;
      return Container(
          child: Scaffold(
              backgroundColor: Theme.of(context).colorScheme.background,
              body: DesktopTab(
                controller: tabController,
                showTitle: true,
                showMaximize: false,
                tabBarHeight: 45.0,
                pageViewBuilder: isClientLocked
                    ? (_) => const UuClientLockScreen()
                    : null,
                onWindowCloseButton: (isWindows && !bind.isIncomingOnly())
                    ? () async {
                        await windowManager.hide();
                        return false;
                      }
                    : null,
                tail: isClientLocked
                    ? null
                    : Offstage(
                        offstage: bind.isIncomingOnly(),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildUpdateBadgeButton(context),
                            _buildAccountButton(context),
                            _buildQuickMenuButton(context),
                          ],
                        ),
                      ),
              )));
    });
    return isMacOS || kUseCompatibleUiMode
        ? tabWidget
        : Obx(
            () => DragToResizeArea(
              resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
              enableResizeEdges: windowManagerEnableResizeEdges,
              child: tabWidget,
            ),
          );
  }
}

class _TitleBarPopupTrigger extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _TitleBarPopupTrigger({required this.child, this.onTap});

  @override
  State<_TitleBarPopupTrigger> createState() => _TitleBarPopupTriggerState();
}

class _TitleBarPopupTriggerState extends State<_TitleBarPopupTrigger> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverBg = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.06);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: _hovered ? hoverBg : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
