import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

const double _kRowHeight = 52;

class _PfColors {
  final bool isDark;
  const _PfColors(this.isDark);

  Color get canvas => isDark ? const Color(0xFF0F1219) : const Color(0xFFF4F6FA);
  Color get card => isDark ? const Color(0xFF171C27) : Colors.white;
  Color get border => isDark ? const Color(0xFF252D3D) : const Color(0xFFE8EDF4);
  Color get divider => isDark ? const Color(0xFF222938) : const Color(0xFFECEFF4);
  Color get fieldBg => isDark ? const Color(0xFF1B2230) : const Color(0xFFF6F8FC);
  Color get textPrimary =>
      isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
  Color get textSecondary =>
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get textMuted => isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
  Color get accent => isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB);
  Color get hover => isDark ? const Color(0xFF1E2636) : const Color(0xFFF1F5F9);
  Color get pillBg => isDark ? const Color(0xFF1E2636) : const Color(0xFFF1F5F9);
}

class _PortForward {
  int localPort;
  String remoteHost;
  int remotePort;

  _PortForward.fromJson(List<dynamic> json)
      : localPort = json[0] as int,
        remoteHost = json[1] as String,
        remotePort = json[2] as int;
}

class PortForwardPage extends StatefulWidget {
  PortForwardPage({
    Key? key,
    required this.id,
    required this.password,
    this.loginMethod = '',
    required this.tabController,
    required this.isRDP,
    required this.isSharedPassword,
    this.forceRelay,
    this.connToken,
  }) : super(key: key);
  final String id;
  final String? password;
  final String loginMethod;
  final DesktopTabController tabController;
  final bool isRDP;
  final bool? forceRelay;
  final bool? isSharedPassword;
  final String? connToken;
  final SimpleWrapper<State<PortForwardPage>?> _lastState = SimpleWrapper(null);

  FFI get ffi => (_lastState.value! as _PortForwardPageState)._ffi;

  @override
  State<PortForwardPage> createState() {
    final state = _PortForwardPageState();
    _lastState.value = state;
    return state;
  }
}

class _PortForwardPageState extends State<PortForwardPage>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController localPortController = TextEditingController();
  final TextEditingController remoteHostController = TextEditingController();
  final TextEditingController remotePortController = TextEditingController();
  RxList<_PortForward> pfs = RxList.empty(growable: true);
  late FFI _ffi;

  @override
  void initState() {
    super.initState();
    _ffi = FFI(null);
    _ffi.start(widget.id,
        isPortForward: true,
        password: widget.password,
        loginMethod: widget.loginMethod,
        isSharedPassword: widget.isSharedPassword,
        forceRelay: widget.forceRelay,
        connToken: widget.connToken,
        isRdp: widget.isRDP);
    Get.put<FFI>(_ffi, tag: 'pf_${widget.id}');
    debugPrint("Port forward page init success with id ${widget.id}");
    // Call onSelected in post frame callback, since we cannot guarantee that the callback will not call setState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.tabController.onSelected?.call(widget.id);
    });
  }

  @override
  void dispose() {
    _ffi.close();
    _ffi.dialogManager.dismissAll();
    Get.delete<FFI>(tag: 'pf_${widget.id}');
    super.dispose();
  }

  bool _isZh(BuildContext context) {
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
    if (lang.toLowerCase().startsWith('zh')) return true;
    final opt = bind.mainGetLocalOption(key: 'lang').toLowerCase();
    return opt.startsWith('zh') || opt.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = _PfColors(isDark);
    return Scaffold(
      backgroundColor: c.canvas,
      body: FutureBuilder(future: () async {
        if (!widget.isRDP) {
          refreshTunnelConfig();
        }
      }(), builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
              children: [
                _buildHeader(context, c),
                const SizedBox(height: 16),
                Obx(() => buildPrompt(context, c)),
                if (widget.isRDP)
                  buildRdp(context, c)
                else ...[
                  _buildAddCard(context, c),
                  const SizedBox(height: 16),
                  _buildTunnelList(context, c),
                ],
              ],
            ),
          ),
        );
      }),
    );
  }

  Widget _buildHeader(BuildContext context, _PfColors c) {
    final isZh = _isZh(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isZh ? '端口映射' : translate('Port Forward'),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                isZh
                    ? '将本机端口安全转发到远程设备的指定端口'
                    : 'Forward a local port to a port on the remote device',
                style: TextStyle(fontSize: 12.5, color: c.textSecondary),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: c.pillBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tag_rounded, size: 13, color: c.textMuted),
              const SizedBox(width: 4),
              Text(
                '${isZh ? '识别码' : 'ID'} ${formatID(widget.id)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cardShell(_PfColors c, Widget child, {EdgeInsetsGeometry? padding}) {
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
        boxShadow: [
          if (!c.isDark)
            BoxShadow(
              color: const Color(0xFF0F172A).withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      padding: padding ?? const EdgeInsets.all(18),
      child: child,
    );
  }

  Widget buildPrompt(BuildContext context, _PfColors c) {
    return Offstage(
      offstage: pfs.isEmpty && !widget.isRDP,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: c.isDark
              ? const Color(0xFF102A22)
              : const Color(0xFFECFDF5),
          borderRadius: BorderRadius.circular(12),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    translate('Listening ...'),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.isDark
                          ? const Color(0xFF6EE7B7)
                          : const Color(0xFF047857),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    translate('not_close_tcp_tip'),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: c.isDark
                          ? const Color(0xFF6EE7B7).withOpacity(0.75)
                          : const Color(0xFF047857).withOpacity(0.8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldBox(
    BuildContext context,
    _PfColors c, {
    required String label,
    required TextEditingController controller,
    required double width,
    List<TextInputFormatter>? inputFormatters,
    String? hint,
    bool center = false,
    TextInputType? keyboardType,
    ValueChanged<String>? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: c.textSecondary,
          ),
        ),
        const SizedBox(height: 5),
        SizedBox(
          width: width,
          height: 38,
          child: TextField(
            controller: controller,
            inputFormatters: inputFormatters,
            keyboardType: keyboardType,
            onSubmitted: onSubmitted,
            textAlign: center ? TextAlign.center : TextAlign.start,
            style: TextStyle(fontSize: 13.5, color: c.textPrimary),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(fontSize: 13, color: c.textMuted),
              filled: true,
              fillColor: c.fieldBg,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(color: c.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(color: c.accent, width: 1.4),
              ),
            ),
          ).workaroundFreezeLinuxMint(),
        ),
      ],
    );
  }

  ButtonStyle _accentButtonStyle(_PfColors c) => ElevatedButton.styleFrom(
        elevation: 0,
        backgroundColor: c.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      );

  Future<void> _submitAdd() async {
    final localPort = int.tryParse(localPortController.text);
    final remotePort = int.tryParse(remotePortController.text);
    if (localPort == null || remotePort == null) return;
    final hostText = remoteHostController.text.trim();
    if (remoteHostController.text.isNotEmpty && hostText.isEmpty) return;
    await bind.sessionAddPortForward(
        sessionId: _ffi.sessionId,
        localPort: localPort,
        remoteHost: hostText.isEmpty ? 'localhost' : hostText,
        remotePort: remotePort);
    localPortController.clear();
    remoteHostController.clear();
    remotePortController.clear();
    refreshTunnelConfig();
  }

  Widget _buildAddCard(BuildContext context, _PfColors c) {
    final isZh = _isZh(context);
    final portInputFormatter = [
      FilteringTextInputFormatter.allow(RegExp(
          r'^([0-9]|[1-9]\d|[1-9]\d{2}|[1-9]\d{3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])$'))
    ];
    return _cardShell(
      c,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.add_circle_outline_rounded, size: 16, color: c.accent),
              const SizedBox(width: 6),
              Text(
                isZh ? '新建映射' : 'New port mapping',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              _fieldBox(context, c,
                  label: translate('Local Port'),
                  controller: localPortController,
                  width: 96,
                  inputFormatters: portInputFormatter,
                  keyboardType: TextInputType.number,
                  center: true,
                  hint: '8080'),
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Icon(Icons.arrow_forward_rounded,
                    size: 16, color: c.textMuted),
              ),
              _fieldBox(context, c,
                  label: translate('Remote Host'),
                  controller: remoteHostController,
                  width: 168,
                  hint: 'localhost'),
              _fieldBox(context, c,
                  label: translate('Remote Port'),
                  controller: remotePortController,
                  width: 96,
                  inputFormatters: portInputFormatter,
                  keyboardType: TextInputType.number,
                  center: true,
                  hint: '80',
                  onSubmitted: (_) => _submitAdd()),
              ElevatedButton(
                onPressed: _submitAdd,
                style: _accentButtonStyle(c),
                child: Text(translate('Add')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTunnelList(BuildContext context, _PfColors c) {
    final isZh = _isZh(context);
    final headerStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: c.textSecondary,
    );
    return _cardShell(
      c,
      Obx(() {
        if (pfs.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            child: Column(
              children: [
                Icon(Icons.lan_outlined, size: 26, color: c.textMuted),
                const SizedBox(height: 10),
                Text(
                  isZh ? '还没有端口映射' : 'No port mappings yet',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isZh
                      ? '在上方填写端口后点击「添加」即可创建第一条映射'
                      : 'Fill in the fields above and press Add to create one',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
              ],
            ),
          );
        }
        final rows = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(
              children: [
                SizedBox(width: 96, child: Text(translate('Local Port'), style: headerStyle)),
                const SizedBox(width: 32),
                Expanded(child: Text(translate('Remote Host'), style: headerStyle)),
                SizedBox(width: 84, child: Text(translate('Remote Port'), style: headerStyle)),
                SizedBox(
                  width: 44,
                  child: Text(
                    translate('Action'),
                    textAlign: TextAlign.right,
                    style: headerStyle,
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1, color: c.divider),
        ];
        for (int i = 0; i < pfs.length; i++) {
          final pf = pfs[i];
          rows.add(_buildTunnelDataRow(context, c, pf));
          if (i != pfs.length - 1) {
            rows.add(Container(height: 1, color: c.divider, margin: const EdgeInsets.symmetric(horizontal: 4)));
          }
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
      }),
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
    );
  }

  Widget _buildTunnelDataRow(BuildContext context, _PfColors c, _PortForward pf) {
    final cellStyle = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      color: c.textPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      height: _kRowHeight,
      child: Row(
        children: [
          const SizedBox(width: 6),
          Container(
            width: 90,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.pillBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(pf.localPort.toString(), style: cellStyle),
          ),
          const SizedBox(width: 8),
          Icon(Icons.arrow_forward_rounded, size: 15, color: c.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              pf.remoteHost,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: cellStyle,
            ),
          ),
          SizedBox(
            width: 84,
            child: Text(pf.remotePort.toString(), style: cellStyle),
          ),
          SizedBox(
            width: 44,
            child: Align(
              alignment: Alignment.centerRight,
              child: UuHoverBox(
                width: 30,
                height: 30,
                borderRadius: 8,
                alignment: Alignment.center,
                onTap: () async {
                  await bind.sessionRemovePortForward(
                      sessionId: _ffi.sessionId, localPort: pf.localPort);
                  refreshTunnelConfig();
                },
                child: Icon(Icons.close_rounded, size: 16, color: c.textMuted),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  void refreshTunnelConfig() async {
    String peer = bind.mainGetPeerSync(id: widget.id);
    Map<String, dynamic> config = jsonDecode(peer);
    List<dynamic> infos = config['port_forwards'] as List;
    List<_PortForward> result = List.empty(growable: true);
    for (var e in infos) {
      result.add(_PortForward.fromJson(e));
    }
    pfs.value = result;
  }

  Widget buildRdp(BuildContext context, _PfColors c) {
    final isZh = _isZh(context);
    return _cardShell(
      c,
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh ? '远程桌面映射' : 'Remote desktop mapping',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isZh
                      ? '在本机打开一个到远程设备的 RDP 端口映射'
                      : 'Open a local RDP tunnel to the remote device',
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            onPressed: () => bind.sessionNewRdp(sessionId: _ffi.sessionId),
            style: _accentButtonStyle(c),
            child: Text(translate('New RDP')),
          ),
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
