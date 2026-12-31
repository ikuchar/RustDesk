import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/animated_rotation_widget.dart';
import 'package:flutter_hbb/common/widgets/custom_password.dart';
import 'package:flutter_hbb/common/widgets/releasehub_updater.dart';
import 'package:flutter_hbb/common/widgets/uu_popup_menu.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/uu_desktop_home_widgets.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/desktop/widgets/update_progress.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart'
    show ensureDefaultBuiltinServerMigrationOnce;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;
import '../widgets/button.dart';

class DesktopHomePage extends StatefulWidget {
  const DesktopHomePage({Key? key}) : super(key: key);

  @override
  State<DesktopHomePage> createState() => _DesktopHomePageState();
}

const borderColor = Color(0xFF2F65BA);

class _DesktopHomePageState extends State<DesktopHomePage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final _leftPaneScrollController = ScrollController();

  @override
  bool get wantKeepAlive => true;
  var systemError = '';
  StreamSubscription? _uniLinksSubscription;
  var svcStopped = false.obs;
  var watchIsCanScreenRecording = false;
  var watchIsProcessTrust = false;
  var watchIsInputMonitoring = false;
  var watchIsCanRecordAudio = false;
  Timer? _updateTimer;
  bool isCardClosed = false;

  final RxBool _editHover = false.obs;
  final RxBool _block = false.obs;
  final RxBool _remoteAssistSwitching = false.obs;
  final RxBool _obscureAssistPassword = false.obs;

  static const String _kDailyModeOpt = 'uu-daily-password-mode';
  static const String _kDailyDateOpt = 'uu-daily-password-date';
  static const String _kDailyValueOpt = 'uu-daily-password-value';
  static const String _kPermanentValueOpt = 'uu-permanent-password-value';
  static const String _kDailyChars =
      'abcdefghjkmnpqrstuvwxyz23456789';

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  String _generateDailyPassword() {
    final rng = Random.secure();
    return List.generate(
      6,
      (_) => _kDailyChars[rng.nextInt(_kDailyChars.length)],
    ).join();
  }

  bool _isDailyPasswordMode(ServerModel model) {
    return model.verificationMethod == kUsePermanentPassword &&
        bind.getLocalFlutterOption(k: _kDailyModeOpt) == 'Y';
  }

  String _currentAssistPassMode(ServerModel model) {
    if (_isDailyPasswordMode(model)) return 'daily';
    if (model.verificationMethod == kUsePermanentPassword) return 'permanent';
    return 'one_time';
  }

  Future<String> _ensureTodayPassword({bool forceRefresh = false}) async {
    final today = _todayKey();
    final savedDate = bind.getLocalFlutterOption(k: _kDailyDateOpt);
    final savedVal = bind.getLocalFlutterOption(k: _kDailyValueOpt);
    if (!forceRefresh && savedDate == today && savedVal.isNotEmpty) {
      return savedVal;
    }
    final nextPwd = _generateDailyPassword();
    await bind.setLocalFlutterOption(k: _kDailyModeOpt, v: 'Y');
    await bind.setLocalFlutterOption(k: _kDailyDateOpt, v: today);
    await bind.setLocalFlutterOption(k: _kDailyValueOpt, v: nextPwd);
    await bind.mainSetPermanentPasswordWithResult(password: nextPwd);
    await gFFI.serverModel.setVerificationMethod(kUsePermanentPassword);
    if (mounted) setState(() {});
    return nextPwd;
  }

  Future<void> _switchAssistPassMode(
      BuildContext context, ServerModel model, String mode) async {
    if (mode == 'one_time') {
      await bind.setLocalFlutterOption(k: _kDailyModeOpt, v: '');
      await model.setVerificationMethod(kUseTemporaryPassword);
      await model.updatePasswordModel();
      if (mounted) setState(() {});
    } else if (mode == 'daily') {
      await _ensureTodayPassword(forceRefresh: false);
      await model.updatePasswordModel();
      if (mounted) setState(() {});
    } else if (mode == 'permanent') {
      final wasDaily = bind.getLocalFlutterOption(k: _kDailyModeOpt) == 'Y';
      final hasPerm =
          (await bind.mainGetCommon(key: 'permanent-password-set')) == 'true';
      final savedPerm = bind.getLocalFlutterOption(k: _kPermanentValueOpt);
      if (wasDaily && savedPerm.isNotEmpty) {
        await bind.mainSetPermanentPasswordWithResult(password: savedPerm);
      } else if (wasDaily || !hasPerm) {
        final saved = await setPasswordDialog();
        if (!saved) {
          final isZh =
              (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
                      .toLowerCase()
                      .startsWith('zh') ||
                  bind
                      .mainGetLocalOption(key: 'lang')
                      .toLowerCase()
                      .startsWith('zh') ||
                  bind.mainGetLocalOption(key: 'lang').isEmpty;
          showVantToast(
            isZh ? '未设置长期密码，无法切换' : 'Set a permanent password first',
            icon: Icons.info_outline_rounded,
          );
          return;
        }
      }
      await bind.setLocalFlutterOption(k: _kDailyModeOpt, v: '');
      await model.setVerificationMethod(kUsePermanentPassword);
      await model.updatePasswordModel();
      if (mounted) setState(() {});
    }
  }

  final GlobalKey _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isIncomingOnly = bind.isIncomingOnly();
    if (isIncomingOnly) {
      return _buildBlock(
        child: Container(
          color: Theme.of(context).scaffoldBackgroundColor,
          alignment: Alignment.topCenter,
          child: buildLeftPane(context),
        ),
      );
    }
    return _buildBlock(
      child: Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: ConnectionPage(
          localDeskCard: buildLocalDeskCard(context),
        ),
      ),
    );
  }

  Widget buildLocalDeskCard(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;
    final subTextColor =
        Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.65);

    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, model, _) {
          final mode = _currentAssistPassMode(model);
          if (mode == 'daily') {
            final savedDate = bind.getLocalFlutterOption(k: _kDailyDateOpt);
            final savedVal = bind.getLocalFlutterOption(k: _kDailyValueOpt);
            if (savedDate != _todayKey() || savedVal.isEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _ensureTodayPassword(forceRefresh: true);
              });
            }
          }

          final modeLabel = mode == 'daily'
              ? (isZh ? '今日密码' : 'Daily Password')
              : (mode == 'permanent'
                  ? (isZh ? '长期密码' : 'Permanent Password')
                  : (isZh ? '单次密码' : 'One-time Password'));
          final dailyPwd = bind.getLocalFlutterOption(k: _kDailyValueOpt);
          final permPwd = bind.getLocalFlutterOption(k: _kPermanentValueOpt);
          final displayPwd = mode == 'daily'
              ? (dailyPwd.isNotEmpty ? dailyPwd : '...')
              : (mode == 'permanent' ? permPwd : model.serverPasswd.text);

          void copyAndShare() {
            final idText = model.serverId.text.trim();
            final shareText = (mode == 'permanent' && displayPwd.isEmpty)
                ? (isZh ? '识别码：$idText' : 'ID: $idText')
                : (isZh
                    ? '识别码：$idText\n$modeLabel：$displayPwd'
                    : 'ID: $idText\n$modeLabel: $displayPwd');
            Clipboard.setData(ClipboardData(text: shareText));
            showVantToast(
              isZh ? '已复制设备信息' : translate('Copied'),
              icon: Icons.check_circle_outline_rounded,
            );
          }

          final iconColor =
              isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
          final hoverBg = isDark
              ? Colors.white.withOpacity(0.08)
              : Colors.black.withOpacity(0.05);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Obx(() {
                final activeCount = stateGlobal.videoConnCount.value;
                if (activeCount <= 0) return const SizedBox.shrink();
                String peerDesc = '';
                try {
                  final raw = _readCmActiveInfoFile();
                  if (raw.isNotEmpty) {
                    final info = jsonDecode(raw) as Map<String, dynamic>;
                    final name = (info['name'] ?? '').toString().trim();
                    final pid = (info['peer_id'] ?? '').toString().trim();
                    var deviceName = (info['hostname'] ?? '').toString().trim();
                    if (deviceName.isEmpty && pid.isNotEmpty) {
                      for (final list in [
                        gFFI.abModel.peersModel.peers,
                        gFFI.groupModel.peersModel.peers,
                        gFFI.recentPeersModel.peers,
                        gFFI.favoritePeersModel.peers,
                        gFFI.lanPeersModel.peers,
                      ]) {
                        final matched =
                            list.firstWhereOrNull((e) => e.id == pid);
                        if (matched != null &&
                            matched.hostname.trim().isNotEmpty) {
                          deviceName = matched.hostname.trim();
                          break;
                        }
                      }
                    }
                    final hostLabel = deviceName.isNotEmpty ? deviceName : pid;
                    if (name.isNotEmpty &&
                        hostLabel.isNotEmpty &&
                        name != hostLabel) {
                      peerDesc = '$name ($hostLabel)';
                    } else if (name.isNotEmpty) {
                      peerDesc = name;
                    } else if (hostLabel.isNotEmpty) {
                      peerDesc = hostLabel;
                    }
                  }
                } catch (_) {}
                return Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                          peerDesc.isNotEmpty
                              ? (isZh
                                  ? '当前设备正在被 $peerDesc 远程控制'
                                  : 'Controlled by $peerDesc')
                              : (isZh
                                  ? '当前设备正在被远程控制'
                                  : 'This device is currently being controlled'),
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
                        borderColor: const Color(0xFFEF4444).withOpacity(0.32),
                        alignment: Alignment.center,
                        onTap: () async {
                          _triggerCmDisconnectFile();
                          showVantToast(
                            isZh ? '已断开远程连接' : 'Disconnected',
                            icon: Icons.link_off_rounded,
                          );
                        },
                        child: Text(
                          isZh ? '断开连接' : translate('Disconnect'),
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
              if (!isOutgoingOnly) buildPresetPasswordWarning(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    isOutgoingOnly
                        ? translate("Outgoing only")
                        : (isZh ? '远程协助本机' : 'This Device'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).textTheme.titleLarge?.color,
                    ),
                  ),
                  if (!isOutgoingOnly) ...[
                    const SizedBox(width: 12),
                    _buildAllowRemoteAssistSwitch(context),
                  ],
                  const Spacer(),
                  if (!isOutgoingOnly)
                    Tooltip(
                      message: isZh ? '复制并分享' : 'Copy & Share',
                      child: UuHoverBox(
                        width: 32,
                        height: 32,
                        borderRadius: 8,
                        hoverColor: hoverBg,
                        alignment: Alignment.center,
                        onTap: copyAndShare,
                        child: UuSvgIcon(
                          'share-2',
                          size: 17,
                          color: iconColor,
                        ),
                      ),
                    ),
                ],
              ),
              if (bind.isCustomClient())
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: loadPowered(context),
                ),
              if (isOutgoingOnly)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    translate("outgoing_only_desk_tip"),
                    style: TextStyle(
                        fontSize: 12, color: subTextColor, height: 1.4),
                  ),
                ),
              if (!isOutgoingOnly) ...[
                const SizedBox(height: 20),
                _buildLocalDeviceInfoRow(context, model, mode, isZh),
              ],
              const ReleaseHubUpdateBanner(),
              Obx(() => buildHelpCards(stateGlobal.updateUrl.value)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLocalDeviceInfoRow(
      BuildContext context, ServerModel model, String mode, bool isZh) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final textPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final hoverBg = isDark
        ? Colors.white.withOpacity(0.06)
        : Colors.black.withOpacity(0.05);

    final modeLabel = mode == 'daily'
        ? (isZh ? '今日密码' : 'Daily Password')
        : (mode == 'permanent'
            ? (isZh ? '长期密码' : 'Permanent Password')
            : (isZh ? '单次密码' : 'One-time Password'));

    final dailyPwd = bind.getLocalFlutterOption(k: _kDailyValueOpt);
    final permPwd = bind.getLocalFlutterOption(k: _kPermanentValueOpt);
    final displayPwd = mode == 'daily'
        ? (dailyPwd.isNotEmpty ? dailyPwd : '...')
        : (mode == 'permanent' ? permPwd : model.serverPasswd.text);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isZh ? '本机识别码' : translate('ID'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: labelColor,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Flexible(
                    child: GestureDetector(
                      onDoubleTap: () {
                        Clipboard.setData(
                            ClipboardData(text: model.serverId.text));
                        showVantToast(
                          isZh ? '已复制识别码' : translate('Copied'),
                          icon: Icons.check_circle_outline_rounded,
                        );
                      },
                      child: Text(
                        model.serverId.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.0,
                          color: textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: translate('Copy'),
                    child: UuHoverBox(
                      borderRadius: 6,
                      hoverColor: hoverBg,
                      padding: const EdgeInsets.all(6),
                      onTap: () {
                        Clipboard.setData(
                            ClipboardData(text: model.serverId.text));
                        showVantToast(
                          isZh ? '已复制识别码' : translate('Copied'),
                          icon: Icons.check_circle_outline_rounded,
                        );
                      },
                      child: UuSvgIcon(
                        'copy',
                        size: 17,
                        color: labelColor,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 24),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Builder(
                builder: (btnCtx) => UuHoverBox(
                  borderRadius: 6,
                  hoverColor: hoverBg,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  onTap: () async {
                    final box = btnCtx.findRenderObject() as RenderBox?;
                    if (box == null) return;
                    final picked = await showUuPopupMenu<String>(
                      context: btnCtx,
                      anchorBox: box,
                      minWidth: 140,
                      entries: [
                        UuMenuEntry.item(
                          value: 'one_time',
                          label: isZh ? '单次密码' : 'One-time Password',
                          svgIcon: 'key-round',
                          selected: mode == 'one_time',
                        ),
                        UuMenuEntry.item(
                          value: 'daily',
                          label: isZh ? '今日密码' : 'Daily Password',
                          svgIcon: 'calendar-clock',
                          selected: mode == 'daily',
                        ),
                        UuMenuEntry.item(
                          value: 'permanent',
                          label: isZh ? '长期密码' : 'Permanent Password',
                          svgIcon: 'shield',
                          selected: mode == 'permanent',
                        ),
                      ],
                    );
                    if (picked != null && picked != mode) {
                      await _switchAssistPassMode(context, model, picked);
                    }
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        modeLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                          color: labelColor,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: labelColor,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 36,
                child: Obx(() {
                  final permNeedsReset =
                      mode == 'permanent' && permPwd.isEmpty;
                  final masked =
                      _obscureAssistPassword.value || permNeedsReset;
                  return Row(
                    children: [
                      Flexible(
                        child: Text(
                          masked ? '• • • • • •' : displayPwd,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: masked ? 18 : 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: masked ? 2.5 : 1.0,
                            color: textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: masked
                            ? (isZh ? '显示密码' : 'Show')
                            : (isZh ? '隐藏密码' : 'Hide'),
                        child: UuHoverBox(
                          borderRadius: 6,
                          hoverColor: hoverBg,
                          padding: const EdgeInsets.all(5),
                          onTap: () async {
                            if (permNeedsReset) {
                              showVantToast(
                                isZh
                                    ? '请重新设置一次长期密码以支持查看与复制'
                                    : 'Set permanent password again to view/copy',
                                icon: Icons.info_outline_rounded,
                              );
                              final saved = await setPasswordDialog();
                              if (saved && mounted) {
                                _obscureAssistPassword.value = false;
                                setState(() {});
                              }
                              return;
                            }
                            _obscureAssistPassword.value = !masked;
                          },
                          child: UuSvgIcon(
                            masked ? 'eye-off' : 'eye',
                            size: 16,
                            color: labelColor,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: translate('Copy'),
                        child: UuHoverBox(
                          borderRadius: 6,
                          hoverColor: hoverBg,
                          padding: const EdgeInsets.all(5),
                          onTap: () async {
                            if (permNeedsReset) {
                              showVantToast(
                                isZh
                                    ? '请重新设置一次长期密码以支持查看与复制'
                                    : 'Set permanent password again to view/copy',
                                icon: Icons.info_outline_rounded,
                              );
                              final saved = await setPasswordDialog();
                              if (saved && mounted) {
                                final updated = bind.getLocalFlutterOption(
                                    k: _kPermanentValueOpt);
                                if (updated.isNotEmpty) {
                                  Clipboard.setData(
                                      ClipboardData(text: updated));
                                  showVantToast(
                                    isZh ? '已复制密码' : translate('Copied'),
                                    icon: Icons.check_circle_outline_rounded,
                                  );
                                }
                                setState(() {});
                              }
                              return;
                            }
                            Clipboard.setData(
                                ClipboardData(text: displayPwd));
                            showVantToast(
                              isZh ? '已复制密码' : translate('Copied'),
                              icon: Icons.check_circle_outline_rounded,
                            );
                          },
                          child: UuSvgIcon(
                            'copy',
                            size: 16,
                            color: labelColor,
                          ),
                        ),
                      ),
                      if (mode == 'permanent')
                        Tooltip(
                          message: translate('Change Password'),
                          child: UuHoverBox(
                            borderRadius: 6,
                            hoverColor: hoverBg,
                            padding: const EdgeInsets.all(5),
                            onTap: () async {
                              await setPasswordDialog();
                              if (mounted) setState(() {});
                            },
                            child: UuSvgIcon(
                              'pencil',
                              size: 15.5,
                              color: labelColor,
                            ),
                          ),
                        )
                      else
                        Tooltip(
                          message: translate('Refresh Password'),
                          child: UuHoverBox(
                            borderRadius: 6,
                            hoverColor: hoverBg,
                            padding: const EdgeInsets.all(5),
                            onTap: () {
                              if (mode == 'daily') {
                                _ensureTodayPassword(forceRefresh: true);
                              } else {
                                bind.mainUpdateTemporaryPassword();
                              }
                            },
                            child: UuSvgIcon(
                              'refresh-cw',
                              size: 15.5,
                              color: labelColor,
                            ),
                          ),
                        ),
                    ],
                  );
                }),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAllowRemoteAssistSwitch(BuildContext context) {
    RemoteAssistController.ensureInit();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;

    return Obx(() {
      final allowed = RemoteAssistController.allowed.value;
      final busy = _remoteAssistSwitching.value;
      final trackColor = allowed
          ? MyTheme.accent
          : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));

      return Tooltip(
        message: isZh
            ? (allowed ? '已允许他人远程协助' : '已关闭他人远程协助')
            : (allowed
                ? 'Remote assistance enabled'
                : 'Remote assistance disabled'),
        child: MouseRegion(
          cursor: busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: busy
                ? null
                : () async {
                    _remoteAssistSwitching.value = true;
                    try {
                      await RemoteAssistController.setAllowed(!allowed);
                    } finally {
                      if (mounted) {
                        _remoteAssistSwitching.value = false;
                      }
                    }
                  },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: 44,
              height: 24,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                alignment:
                    allowed ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.16),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildBlock({required Widget child}) {
    return buildRemoteBlock(
        block: _block, mask: true, use: canBeBlocked, child: child);
  }

  Widget buildLeftPane(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    final isOutgoingOnly = bind.isOutgoingOnly();
    final children = <Widget>[
      if (!isOutgoingOnly) buildPresetPasswordWarning(),
      if (bind.isCustomClient())
        Align(
          alignment: Alignment.center,
          child: loadPowered(context),
        ),
      Align(
        alignment: Alignment.center,
        child: loadLogo(),
      ),
      buildTip(context),
      if (!isOutgoingOnly) buildIDBoard(context),
      if (!isOutgoingOnly) buildPasswordBoard(context),
      FutureBuilder<Widget>(
        future: Future.value(
            Obx(() => buildHelpCards(stateGlobal.updateUrl.value))),
        builder: (_, data) {
          if (data.hasData) {
            if (isIncomingOnly) {
              if (isInHomePage()) {
                Future.delayed(Duration(milliseconds: 300), () {
                  _updateWindowSize();
                });
              }
            }
            return data.data!;
          } else {
            return const Offstage();
          }
        },
      ),
    ];
    if (isIncomingOnly) {
      children.addAll([
        Divider(),
        OnlineStatusWidget(
          onSvcStatusChanged: () {
            if (isInHomePage()) {
              Future.delayed(Duration(milliseconds: 300), () {
                _updateWindowSize();
              });
            }
          },
        ).marginOnly(bottom: 6, right: 6)
      ]);
    }
    final textColor = Theme.of(context).textTheme.titleLarge?.color;
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Container(
        width: isIncomingOnly ? 280.0 : 200.0,
        color: Theme.of(context).colorScheme.background,
        child: Stack(
          children: [
            Column(
              children: [
                SingleChildScrollView(
                  controller: _leftPaneScrollController,
                  child: Column(
                    key: _childKey,
                    children: children,
                  ),
                ),
                Expanded(child: Container())
              ],
            ),
            if (isOutgoingOnly)
              Positioned(
                bottom: 6,
                left: 12,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    child: Obx(
                      () => Icon(
                        Icons.settings,
                        color: _editHover.value
                            ? textColor
                            : Colors.grey.withOpacity(0.5),
                        size: 22,
                      ),
                    ),
                    onTap: () => {
                      if (DesktopSettingPage.tabKeys.isNotEmpty)
                        {
                          DesktopSettingPage.switch2page(
                              DesktopSettingPage.tabKeys[0])
                        }
                    },
                    onHover: (value) => _editHover.value = value,
                  ),
                ),
              )
          ],
        ),
      ),
    );
  }

  buildRightPane(BuildContext context) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: ConnectionPage(),
    );
  }

  buildIDBoard(BuildContext context) {
    final model = gFFI.serverModel;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final slotBg =
        isDark ? const Color(0xFF11141B) : const Color(0xFFF6F8FC);
    final slotBorder =
        isDark ? const Color(0xFF262C3A) : const Color(0xFFE2E8F0);
    final labelColor =
        Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.55);

    return Container(
      height: 74,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: slotBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: slotBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  translate("ID"),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: labelColor,
                  ),
                ),
                const SizedBox(height: 2),
                GestureDetector(
                  onDoubleTap: () {
                    Clipboard.setData(
                        ClipboardData(text: model.serverId.text));
                    showToast(translate("Copied"));
                  },
                  child: TextFormField(
                    controller: model.serverId,
                    readOnly: true,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: MyTheme.accent,
                    ),
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
          ),
          Tooltip(
            message: translate('Copy'),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                Clipboard.setData(ClipboardData(text: model.serverId.text));
                showToast(translate("Copied"));
              },
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: MyTheme.accent.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.copy_rounded,
                  size: 16,
                  color: MyTheme.accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildPopupMenu(BuildContext context) {
    final textColor = Theme.of(context).textTheme.titleLarge?.color;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    RxBool hover = false.obs;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: DesktopTabPage.onAddSetting,
      child: Tooltip(
        message: translate('Settings'),
        child: Obx(
          () => Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: hover.value
                  ? (isDark ? const Color(0xFF232836) : const Color(0xFFF1F5F9))
                  : Colors.transparent,
            ),
            child: Icon(
              Icons.settings_outlined,
              size: 18,
              color: hover.value ? textColor : textColor?.withOpacity(0.6),
            ),
          ),
        ),
      ),
      onHover: (value) => hover.value = value,
    );
  }

  buildPasswordBoard(BuildContext context) {
    return ChangeNotifierProvider.value(
        value: gFFI.serverModel,
        child: Consumer<ServerModel>(
          builder: (context, model, child) {
            return buildPasswordBoard2(context, model);
          },
        ));
  }

  buildPasswordBoard2(BuildContext context, ServerModel model) {
    RxBool refreshHover = false.obs;
    RxBool editHover = false.obs;
    RxBool copyHover = false.obs;
    final textColor = Theme.of(context).textTheme.titleLarge?.color;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final slotBg =
        isDark ? const Color(0xFF11141B) : const Color(0xFFF6F8FC);
    final slotBorder =
        isDark ? const Color(0xFF262C3A) : const Color(0xFFE2E8F0);
    final mutedIconColor = textColor?.withOpacity(0.45) ?? Colors.grey;
    final showOneTime = model.approveMode != 'click' &&
        model.verificationMethod != kUsePermanentPassword;

    return Container(
      height: 74,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: slotBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: slotBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  translate("One-time Password"),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: textColor?.withOpacity(0.55),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                GestureDetector(
                  onDoubleTap: () {
                    if (showOneTime) {
                      Clipboard.setData(
                          ClipboardData(text: model.serverPasswd.text));
                      showToast(translate("Copied"));
                    }
                  },
                  child: TextFormField(
                    controller: model.serverPasswd,
                    readOnly: true,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
          ),
          if (showOneTime)
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () {
                Clipboard.setData(ClipboardData(text: model.serverPasswd.text));
                showToast(translate("Copied"));
              },
              onHover: (value) => copyHover.value = value,
              child: Tooltip(
                message: translate('Copy'),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Obx(() => Icon(
                        Icons.copy_outlined,
                        color: copyHover.value ? textColor : mutedIconColor,
                        size: 16,
                      )),
                ),
              ),
            ),
          if (showOneTime)
            AnimatedRotationWidget(
              onPressed: () => bind.mainUpdateTemporaryPassword(),
              child: Tooltip(
                message: translate('Refresh Password'),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Obx(() => RotatedBox(
                      quarterTurns: 2,
                      child: Icon(
                        Icons.refresh_rounded,
                        color: refreshHover.value ? textColor : mutedIconColor,
                        size: 17,
                      ))),
                ),
              ),
              onHover: (value) => refreshHover.value = value,
            ),
          if (!bind.isDisableSettings())
            InkWell(
              borderRadius: BorderRadius.circular(6),
              child: Tooltip(
                message: translate('Change Password'),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Obx(
                    () => Icon(
                      Icons.edit_outlined,
                      color: editHover.value ? textColor : mutedIconColor,
                      size: 16,
                    ),
                  ),
                ),
              ),
              onTap: () =>
                  DesktopSettingPage.switch2page(SettingsTabKey.safety),
              onHover: (value) => editHover.value = value,
            ),
        ],
      ),
    );
  }

  buildTip(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    return Padding(
      padding:
          const EdgeInsets.only(left: 20.0, right: 16, top: 16.0, bottom: 5),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              if (!isOutgoingOnly)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    translate("Your Desktop"),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
            ],
          ),
          SizedBox(
            height: 10.0,
          ),
          if (!isOutgoingOnly)
            Text(
              translate("desk_tip"),
              overflow: TextOverflow.clip,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (isOutgoingOnly)
            Text(
              translate("outgoing_only_desk_tip"),
              overflow: TextOverflow.clip,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget buildHelpCards(String updateUrl) {
    if (false &&
        isWindows &&
        !bind.isDisableInstallation() &&
        bind.mainIsInstalled() &&
        !bind.isOutgoingOnly() &&
        !mainGetBoolOptionSync(kOptionStopService) &&
        !bind.mainIsInstalledDaemon(prompt: false)) {
      return buildInstallCard("", "install_daemon_tip", "Install", () async {
        await rustDeskWinManager.closeAllSubWindows();
        await start_service(true);
      });
    }
    if (false &&
        !bind.isCustomClient() &&
        updateUrl.isNotEmpty &&
        !isCardClosed &&
        bind.mainUriPrefixSync().contains('rustdesk')) {
      final isToUpdate = (isWindows || isMacOS) && bind.mainIsInstalled();
      String btnText = isToUpdate ? 'Update' : 'Download';
      GestureTapCallback onPressed = () async {
        final Uri url = Uri.parse('https://rustdesk.com/download');
        await launchUrl(url);
      };
      if (isToUpdate) {
        onPressed = () {
          handleUpdate(updateUrl);
        };
      }
      return buildInstallCard(
          "Status",
          "${translate("new-version-of-{${bind.mainGetAppNameSync()}}-tip")} (${bind.mainGetNewVersion()}).",
          btnText,
          onPressed,
          closeButton: true,
          help: isToUpdate ? 'Changelog' : null,
          link: isToUpdate
              ? 'https://github.com/rustdesk/rustdesk/releases/tag/${bind.mainGetNewVersion()}'
              : null);
    }
    if (systemError.isNotEmpty) {
      return buildInstallCard("", systemError, "", () {});
    }

    if (false && isWindows && !bind.isDisableInstallation()) {
      if (!bind.mainIsInstalled()) {
        return buildInstallCard(
            "", bind.isOutgoingOnly() ? "" : "install_tip", "Install",
            () async {
          await rustDeskWinManager.closeAllSubWindows();
          bind.mainGotoInstall();
        });
      } else if (bind.mainIsInstalledLowerVersion()) {
        return buildInstallCard(
            "Status", "Your installation is lower version.", "Click to upgrade",
            () async {
          await rustDeskWinManager.closeAllSubWindows();
          bind.mainUpdateMe();
        });
      }
    } else if (isMacOS) {
      final isOutgoingOnly = bind.isOutgoingOnly();
      if (!(isOutgoingOnly || bind.mainIsCanScreenRecording(prompt: false))) {
        return buildInstallCard("Permissions", "config_screen", "Configure",
            () async {
          bind.mainIsCanScreenRecording(prompt: true);
          // macOS shows the request prompt only once per app, so later
          // presses would do nothing without opening the settings pane.
          launchUrl(Uri.parse(
              'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
          watchIsCanScreenRecording = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!isOutgoingOnly && !bind.mainIsProcessTrusted(prompt: false)) {
        return buildInstallCard("Permissions", "config_acc", "Configure",
            () async {
          bind.mainIsProcessTrusted(prompt: true);
          watchIsProcessTrust = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!bind.mainIsCanInputMonitoring(prompt: false)) {
        return buildInstallCard("Permissions", "config_input", "Configure",
            () async {
          bind.mainIsCanInputMonitoring(prompt: true);
          watchIsInputMonitoring = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!isOutgoingOnly &&
          !svcStopped.value &&
          bind.mainIsInstalled() &&
          !bind.mainIsInstalledDaemon(prompt: false)) {
        return buildInstallCard("", "install_daemon_tip", "Install", () async {
          bind.mainIsInstalledDaemon(prompt: true);
        });
      }
      //// Disable microphone configuration for macOS. We will request the permission when needed.
      // else if ((await osxCanRecordAudio() !=
      //     PermissionAuthorizeType.authorized)) {
      //   return buildInstallCard("Permissions", "config_microphone", "Configure",
      //       () async {
      //     osxRequestAudio();
      //     watchIsCanRecordAudio = true;
      //   });
      // }
    } else if (isLinux) {
      if (bind.isOutgoingOnly()) {
        return Container();
      }
      final LinuxCards = <Widget>[];
      final drmSupported = bind.mainIsInstalled() &&
          bind.mainGetCommonSync(key: 'is-drm-capture-supported') == 'true';
      if (drmSupported && mainGetBoolOptionSync(kOptionAllowDrmCapture)) {
        // DRM capture reaches the session and the login screen: no warning.
      } else if (drmSupported &&
          !isOptionFixed(kOptionAllowDrmCapture) &&
          !bind.isDisableSettings()) {
        final currentIsWayland = bind.mainCurrentIsWayland();
        if (currentIsWayland || bind.mainIsLoginWayland()) {
          LinuxCards.add(buildInstallCard(
              "Warning",
              currentIsWayland ? "wayland-drm-tip" : "login-wayland-drm-tip",
              "Enable", () async {
            await mainSetBoolOption(kOptionAllowDrmCapture, true);
            setState(() {});
          },
              marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
              help: 'Help',
              link: currentIsWayland
                  ? 'https://rustdesk.com/docs/en/client/linux/#x11-required'
                  : 'https://rustdesk.com/docs/en/client/linux/#login-screen'));
        }
      } else if (bind.mainCurrentIsWayland()) {
        LinuxCards.add(buildInstallCard(
            "Warning", "wayland_experiment_tip", "", () async {},
            marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
            help: 'Help',
            link: 'https://rustdesk.com/docs/en/client/linux/#x11-required'));
      } else if (bind.mainIsLoginWayland()) {
        LinuxCards.add(buildInstallCard("Warning",
            "Login screen using Wayland is not supported", "", () async {},
            marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
            help: 'Help',
            link: 'https://rustdesk.com/docs/en/client/linux/#login-screen'));
      }
      if (LinuxCards.isNotEmpty) {
        return Column(
          children: LinuxCards,
        );
      }
    }
    if (bind.isIncomingOnly()) {
      final quitButtonText =
          bind.mainGetBuildinOption(key: kOptionQuitButtonText).trim();
      return Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton(
          onPressed: () {
            SystemNavigator.pop(); // Close the application
            // https://github.com/flutter/flutter/issues/66631
            if (isWindows) {
              exit(0);
            }
          },
          child: Text(quitButtonText.isEmpty ? translate('Quit') : quitButtonText),
        ),
      ).marginAll(14);
    }
    return Container();
  }

  Widget buildInstallCard(String title, String content, String btnText,
      GestureTapCallback onPressed,
      {double marginTop = 20.0,
      String? help,
      String? link,
      bool? closeButton,
      String? closeOption}) {
    if (bind.mainGetBuildinOption(key: kOptionHideHelpCards) == 'Y' &&
        content != 'install_daemon_tip') {
      return const SizedBox();
    }
    void closeCard() async {
      if (closeOption != null) {
        await bind.mainSetLocalOption(key: closeOption, value: 'N');
        if (bind.mainGetLocalOption(key: closeOption) == 'N') {
          setState(() {
            isCardClosed = true;
          });
        }
      } else {
        setState(() {
          isCardClosed = true;
        });
      }
    }

    return Stack(
      children: [
        Container(
          margin: EdgeInsets.fromLTRB(
              0, 12, 0, bind.isIncomingOnly() ? marginTop : 0),
          child: Container(
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF1E3A8A),
                      Color(0xFF1E6BFF),
                    ],
                  )),
              padding: const EdgeInsets.all(14),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: (title.isNotEmpty
                          ? <Widget>[
                              Center(
                                  child: Text(
                                translate(title),
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15),
                              ).marginOnly(bottom: 6)),
                            ]
                          : <Widget>[]) +
                      <Widget>[
                        if (content.isNotEmpty)
                          Text(
                            translate(content),
                            style: TextStyle(
                                height: 1.5,
                                color: Colors.white,
                                fontWeight: FontWeight.normal,
                                fontSize: 13),
                          ).marginOnly(bottom: 20)
                      ] +
                      (btnText.isNotEmpty
                          ? <Widget>[
                              Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    FixedWidthButton(
                                      width: 150,
                                      padding: 8,
                                      isOutline: true,
                                      text: translate(btnText),
                                      textColor: Colors.white,
                                      borderColor: Colors.white,
                                      textSize: 20,
                                      radius: 10,
                                      onTap: onPressed,
                                    )
                                  ])
                            ]
                          : <Widget>[]) +
                      (help != null
                          ? <Widget>[
                              Center(
                                  child: InkWell(
                                      onTap: () async =>
                                          await launchUrl(Uri.parse(link!)),
                                      child: Text(
                                        translate(help),
                                        style: TextStyle(
                                            decoration:
                                                TextDecoration.underline,
                                            color: Colors.white,
                                            fontSize: 12),
                                      )).marginOnly(top: 6)),
                            ]
                          : <Widget>[]))),
        ),
        if (closeButton != null && closeButton == true)
          Positioned(
            top: 18,
            right: 0,
            child: IconButton(
              icon: Icon(
                Icons.close,
                color: Colors.white,
                size: 20,
              ),
              onPressed: closeCard,
            ),
          ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    if (bind.getLocalFlutterOption(k: 'uu-default-remote-modify-init') != 'Y') {
      bind.mainSetOption(
          key: kOptionAllowRemoteConfigModification, value: 'Y');
      bind.mainSetLocalOption(
          key: kOptionAllowRemoteCmModification, value: 'Y');
      bind.setLocalFlutterOption(k: 'uu-default-remote-modify-init', v: 'Y');
    }
    ensureDefaultBuiltinServerMigrationOnce();
    _updateTimer = periodic_immediate(const Duration(seconds: 1), () async {
      await gFFI.serverModel.fetchID();
      final error = await bind.mainGetError();
      if (systemError != error) {
        systemError = error;
        setState(() {});
      }
      final v = await mainGetBoolOption(kOptionStopService);
      if (v != svcStopped.value) {
        svcStopped.value = v;
        setState(() {});
      }
      if (watchIsCanScreenRecording) {
        if (bind.mainIsCanScreenRecording(prompt: false)) {
          watchIsCanScreenRecording = false;
          setState(() {});
        }
      }
      if (watchIsProcessTrust) {
        if (bind.mainIsProcessTrusted(prompt: false)) {
          watchIsProcessTrust = false;
          setState(() {});
        }
      }
      if (watchIsInputMonitoring) {
        if (bind.mainIsCanInputMonitoring(prompt: false)) {
          watchIsInputMonitoring = false;
          // Do not notify for now.
          // Monitoring may not take effect until the process is restarted.
          // rustDeskWinManager.call(
          //     WindowType.RemoteDesktop, kWindowDisableGrabKeyboard, '');
          setState(() {});
        }
      }
      if (watchIsCanRecordAudio) {
        if (isMacOS) {
          Future.microtask(() async {
            if ((await osxCanRecordAudio() ==
                PermissionAuthorizeType.authorized)) {
              watchIsCanRecordAudio = false;
              setState(() {});
            }
          });
        } else {
          watchIsCanRecordAudio = false;
          setState(() {});
        }
      }
    });
    Get.put<RxBool>(svcStopped, tag: 'stop-service');
    rustDeskWinManager.registerActiveWindowListener(onActiveWindowChanged);

    screenToMap(window_size.Screen screen) => {
          'frame': {
            'l': screen.frame.left,
            't': screen.frame.top,
            'r': screen.frame.right,
            'b': screen.frame.bottom,
          },
          'visibleFrame': {
            'l': screen.visibleFrame.left,
            't': screen.visibleFrame.top,
            'r': screen.visibleFrame.right,
            'b': screen.visibleFrame.bottom,
          },
          'scaleFactor': screen.scaleFactor,
        };

    bool isChattyMethod(String methodName) {
      switch (methodName) {
        case kWindowBumpMouse: return true;
      }

      return false;
    }

    rustDeskWinManager.setMethodHandler((call, fromWindowId) async {
      if (!isChattyMethod(call.method)) {
        debugPrint(
          "[Main] call ${call.method} with args ${call.arguments} from window $fromWindowId");
      }
      if (call.method == kWindowMainWindowOnTop) {
        windowOnTop(null);
      } else if (call.method == kWindowRefreshCurrentUser) {
        gFFI.userModel.refreshCurrentUser();
      } else if (call.method == kWindowGetScreenList) {
        return jsonEncode(
            (await window_size.getScreenList()).map(screenToMap).toList());
      } else if (call.method == kWindowActionRebuild) {
        reloadCurrentWindow();
      } else if (call.method == kWindowEventShow) {
        await rustDeskWinManager.registerActiveWindow(call.arguments["id"]);
      } else if (call.method == kWindowEventHide) {
        await rustDeskWinManager.unregisterActiveWindow(call.arguments['id']);
      } else if (call.method == kWindowEventRemoteSessionsChanged) {
        try {
          final args = jsonDecode(call.arguments as String);
          final wId = args['window_id'] as int?;
          final ids = (args['peer_ids'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const <String>[];
          if (wId != null) {
            rustDeskWinManager.updateRemoteWindowPeerIds(wId, ids);
          }
        } catch (_) {}
      } else if (call.method == kWindowConnect) {
        await connectMainDesktop(
          call.arguments['id'],
          isFileTransfer: call.arguments['isFileTransfer'],
          isViewCamera: call.arguments['isViewCamera'],
          isTerminal: call.arguments['isTerminal'],
          isTcpTunneling: call.arguments['isTcpTunneling'],
          isRDP: call.arguments['isRDP'],
          password: call.arguments['password'],
          forceRelay: call.arguments['forceRelay'],
          connToken: call.arguments['connToken'],
          loginMethod: call.arguments['loginMethod'] ?? '',
        );
      } else if (call.method == kWindowBumpMouse) {
        return RdPlatformChannel.instance.bumpMouse(
          dx: call.arguments['dx'],
          dy: call.arguments['dy']);
      } else if (call.method == kWindowEventMoveTabToNewWindow) {
        final args = call.arguments.split(',');
        int? windowId;
        try {
          windowId = int.parse(args[0]);
        } catch (e) {
          debugPrint("Failed to parse window id '${call.arguments}': $e");
        }
        WindowType? windowType;
        try {
          windowType = WindowType.values.byName(args[3]);
        } catch (e) {
          debugPrint("Failed to parse window type '${call.arguments}': $e");
        }
        if (windowId != null && windowType != null) {
          await rustDeskWinManager.moveTabToNewWindow(
              windowId, args[1], args[2], windowType);
        }
      } else if (call.method == kWindowEventOpenMonitorSession) {
        final args = jsonDecode(call.arguments);
        final windowId = args['window_id'] as int;
        final peerId = args['peer_id'] as String;
        final display = args['display'] as int;
        final displayCount = args['display_count'] as int;
        final windowType = args['window_type'] as int;
        final screenRect = parseParamScreenRect(args);
        await rustDeskWinManager.openMonitorSession(
            windowId, peerId, display, displayCount, screenRect, windowType);
      } else if (call.method == kWindowEventRemoteWindowCoords) {
        final windowId = int.tryParse(call.arguments);
        if (windowId != null) {
          return jsonEncode(
              await rustDeskWinManager.getOtherRemoteWindowCoords(windowId));
        }
      }
    });
    _uniLinksSubscription = listenUniLinks();

    if (bind.isIncomingOnly()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateWindowSize();
      });
    }
    WidgetsBinding.instance.addObserver(this);
  }

  _updateWindowSize() {
    RenderObject? renderObject = _childKey.currentContext?.findRenderObject();
    if (renderObject == null) {
      return;
    }
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      if (size != imcomingOnlyHomeSize) {
        imcomingOnlyHomeSize = size;
        windowManager.setSize(getIncomingOnlyHomeSize());
      }
    }
  }

  @override
  void dispose() {
    _uniLinksSubscription?.cancel();
    Get.delete<RxBool>(tag: 'stop-service');
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      shouldBeBlocked(_block, canBeBlocked);
    }
  }
}

Future<bool> setPasswordDialog({VoidCallback? notEmptyCallback}) async {
  final p0 = TextEditingController(text: "");
  final p1 = TextEditingController(text: "");
  final f0 = FocusNode();
  final f1 = FocusNode();
  var errMsg = "";
  var obscure0 = true;
  var obscure1 = true;
  var savedNonEmpty = false;
  final localPasswordSet =
      (await bind.mainGetCommon(key: "local-permanent-password-set")) == "true";
  final permanentPasswordSet =
      (await bind.mainGetCommon(key: "permanent-password-set")) == "true";
  final presetPassword = permanentPasswordSet && !localPasswordSet;
  var canSubmit = false;
  final RxString rxPass = "".obs;
  final rules = <ValidationRule>[
    DigitValidationRule(),
    LowercaseValidationRule(),
    MinCharactersValidationRule(6),
  ];
  final maxLength = bind.mainMaxEncryptLen();
  final statusTip = localPasswordSet
      ? translate('password-hidden-tip')
      : (presetPassword ? translate('preset-password-in-use-tip') : '');

  Future.delayed(const Duration(milliseconds: 100), () {
    if (f0.canRequestFocus) f0.requestFocus();
  });

  await gFFI.dialogManager.show((setState, close, context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;
    final inputFill =
        isDark ? const Color(0xFF141821) : const Color(0xFFF6F8FC);
    final inputBorder =
        isDark ? const Color(0xFF262E3E) : const Color(0xFFE2E8F0);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    InputDecoration fieldDeco(
        String hint, bool obscured, VoidCallback toggleObscure) {
      return InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 13.5, color: muted.withOpacity(0.8)),
        counterText: '',
        filled: true,
        fillColor: inputFill,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        prefixIcon: Padding(
          padding: const EdgeInsets.all(11),
          child: UuSvgIcon('key-round', size: 16, color: muted),
        ),
        suffixIcon: IconButton(
          splashRadius: 16,
          icon: UuSvgIcon(
            obscured ? 'eye-off' : 'eye',
            size: 16,
            color: muted,
          ),
          onPressed: toggleObscure,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: inputBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: MyTheme.accent, width: 1.5),
        ),
      );
    }

    updateCanSubmit() {
      canSubmit = p0.text.trim().isNotEmpty || p1.text.trim().isNotEmpty;
    }

    submit() async {
      if (!canSubmit) {
        return;
      }
      setState(() => errMsg = "");
      final pass = p0.text.trim();
      if (pass.isNotEmpty) {
        final Iterable violations = rules.where((r) => !r.validate(pass));
        if (violations.isNotEmpty) {
          setState(() {
            errMsg = violations.map((r) => r.name).join('、');
          });
          f0.requestFocus();
          return;
        }
      }
      if (p1.text.trim() != pass) {
        setState(() {
          errMsg = translate("The confirmation is not identical.");
        });
        f1.requestFocus();
        return;
      }
      final ok = await bind.mainSetPermanentPasswordWithResult(password: pass);
      if (!ok) {
        setState(() {
          errMsg = translate("Failed");
        });
        return;
      }
      await bind.setLocalFlutterOption(
          k: 'uu-permanent-password-value', v: pass);
      if (pass.isNotEmpty) {
        savedNonEmpty = true;
        notEmptyCallback?.call();
      }
      close();
      showVantToast(
        isZh ? '固定密码已更新' : translate('Successful'),
        icon: Icons.check_circle_outline_rounded,
      );
    }

    return CustomAlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 20, 6),
      contentBoxConstraints:
          const BoxConstraints(minWidth: 380, maxWidth: 420),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: MyTheme.accent.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child:
                const UuSvgIcon('key-round', size: 19, color: MyTheme.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  translate("Set Password"),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isZh
                      ? '设置用于无人值守连接的固定访问密码'
                      : 'Set a permanent password for unattended access',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: p0,
              focusNode: f0,
              obscureText: obscure0,
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\x20-\x7E]')),
              ],
              autocorrect: false,
              enableSuggestions: false,
              maxLength: maxLength,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => f1.requestFocus(),
              onChanged: (value) {
                rxPass.value = value.trim();
                setState(() {
                  errMsg = '';
                  updateCanSubmit();
                });
              },
              style: const TextStyle(fontSize: 14),
              decoration: fieldDeco(
                translate('Password'),
                obscure0,
                () => setState(() => obscure0 = !obscure0),
              ),
            ).workaroundFreezeLinuxMint(),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 10),
              child: PasswordStrengthIndicator(password: rxPass),
            ),
            TextField(
              controller: p1,
              focusNode: f1,
              obscureText: obscure1,
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\x20-\x7E]')),
              ],
              autocorrect: false,
              enableSuggestions: false,
              maxLength: maxLength,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => submit(),
              onChanged: (value) {
                setState(() {
                  errMsg = '';
                  updateCanSubmit();
                });
              },
              style: const TextStyle(fontSize: 14),
              decoration: fieldDeco(
                translate('Confirmation'),
                obscure1,
                () => setState(() => obscure1 = !obscure1),
              ),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 12),
            Obx(() => Wrap(
                  runSpacing: 6,
                  spacing: 6,
                  children: rules.map((e) {
                    final checked = e.validate(rxPass.value.trim());
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: checked
                            ? const Color(0xFF10B981).withOpacity(0.12)
                            : (isDark
                                ? const Color(0xFF1E2534)
                                : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            checked
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                            size: 13,
                            color: checked ? const Color(0xFF10B981) : muted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            e.name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight:
                                  checked ? FontWeight.w500 : FontWeight.w400,
                              color: checked ? const Color(0xFF10B981) : muted,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                )),
            if (statusTip.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: const Color(0xFFF59E0B).withOpacity(0.25)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        size: 15, color: Color(0xFFF59E0B)),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        statusTip,
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (errMsg.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: const Color(0xFFEF4444).withOpacity(0.28)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 16, color: Color(0xFFEF4444)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        errMsg,
                        style: const TextStyle(
                            fontSize: 12.5, color: Color(0xFFEF4444)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                if (localPasswordSet) ...[
                  SizedBox(
                    height: 38,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFEF4444),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      onPressed: () async {
                        setState(() => errMsg = "");
                        final ok = await bind.mainSetPermanentPasswordWithResult(
                            password: "");
                        if (!ok) {
                          setState(() => errMsg = translate("Failed"));
                          return;
                        }
                        close();
                        showVantToast(
                          isZh ? '已清除固定密码' : translate('Successful'),
                          icon: Icons.check_circle_outline_rounded,
                        );
                      },
                      child: Text(
                        translate('Remove'),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                SizedBox(
                  height: 38,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: inputBorder),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    onPressed: close,
                    child: Text(
                      translate('Cancel'),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Theme.of(context).textTheme.bodyMedium?.color,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  height: 38,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: MyTheme.accent,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: MyTheme.accent.withOpacity(0.45),
                      disabledForegroundColor: Colors.white.withOpacity(0.85),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    onPressed: canSubmit ? submit : null,
                    child: Text(
                      translate('OK'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      onSubmit: canSubmit ? submit : null,
      onCancel: close,
    );
  });

  p0.dispose();
  p1.dispose();
  f0.dispose();
  f1.dispose();
  return savedNonEmpty;
}


Directory _homeCmIpcDir() {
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

String _readCmActiveInfoFile() {
  try {
    final f =
        File('${_homeCmIpcDir().path}${Platform.pathSeparator}cm_active_info.json');
    if (f.existsSync()) {
      return f.readAsStringSync();
    }
  } catch (_) {}
  return '';
}

void _triggerCmDisconnectFile() {
  try {
    final f =
        File('${_homeCmIpcDir().path}${Platform.pathSeparator}cm_disconnect.req');
    f.writeAsStringSync(
        DateTime.now().millisecondsSinceEpoch.toString(),
        flush: true);
  } catch (_) {}
}
