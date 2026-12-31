import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/api_server_warning.dart';
import 'package:flutter_hbb/common/widgets/setting_widgets.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/common/widgets/uu_popup_menu.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../models/platform_model.dart';

void _showSuccess() {
  showToast(translate("Successful"));
}

void setTemporaryPasswordLengthDialog(
    OverlayDialogManager dialogManager) async {
  List<String> lengths = ['6', '8', '10'];
  String length = await bind.mainGetOption(key: "temporary-password-length");
  var index = lengths.indexOf(length);
  if (index < 0) index = 0;
  length = lengths[index];
  dialogManager.show((setState, close, context) {
    setLength(newValue) {
      final oldValue = length;
      if (oldValue == newValue) return;
      setState(() {
        length = newValue;
      });
      bind.mainSetOption(key: "temporary-password-length", value: newValue);
      bind.mainUpdateTemporaryPassword();
      Future.delayed(Duration(milliseconds: 200), () {
        close();
        _showSuccess();
      });
    }

    return CustomAlertDialog(
      title: Text(translate("Set one-time password length")),
      content: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: lengths
              .map(
                (value) => Row(
                  children: [
                    Text(value),
                    Radio(
                        value: value, groupValue: length, onChanged: setLength),
                  ],
                ),
              )
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}

void showServerSettings(OverlayDialogManager dialogManager,
    void Function(VoidCallback) setState) async {
  Map<String, dynamic> options = {};
  try {
    options = jsonDecode(await bind.mainGetOptions());
  } catch (e) {
    print("Invalid server config: $e");
  }
  showServerSettingsWithValue(
      ServerConfig.fromOptions(options), dialogManager, setState);
}

const String kUuServerModeOpt = 'uu-server-mode';
const String kUuCustomServerConfigOpt = 'uu-custom-server-config';
const String kUuServerSwitchMigratedV1Opt = 'uu-server-switch-migrated-v1';

Future<void> ensureDefaultBuiltinServerMigrationOnce() async {
  if (isWeb) return;
  if (bind.getLocalFlutterOption(k: kUuServerSwitchMigratedV1Opt) == 'Y') {
    return;
  }
  try {
    final curId =
        bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim();
    final curRelay = bind.mainGetOptionSync(key: 'relay-server').trim();
    final curApi = bind.mainGetOptionSync(key: 'api-server').trim();
    final curKey = bind.mainGetOptionSync(key: 'key').trim();
    if (curId.isNotEmpty ||
        curRelay.isNotEmpty ||
        curApi.isNotEmpty ||
        curKey.isNotEmpty) {
      final existingBackup =
          bind.getLocalFlutterOption(k: kUuCustomServerConfigOpt).trim();
      if (existingBackup.isEmpty) {
        await _saveCustomServerConfig(ServerConfig(
          idServer: curId,
          relayServer: curRelay,
          apiServer: curApi,
          key: curKey,
        ));
      }
      await bind.mainSetOption(key: 'custom-rendezvous-server', value: '');
      await bind.mainSetOption(key: 'relay-server', value: '');
      await bind.mainSetOption(key: 'api-server', value: '');
      await bind.mainSetOption(key: 'key', value: '');
    }
    await bind.setLocalFlutterOption(k: kUuServerModeOpt, v: 'builtin');
    await bind.setLocalFlutterOption(k: kUuServerSwitchMigratedV1Opt, v: 'Y');
  } catch (e) {
    debugPrint('ensureDefaultBuiltinServerMigrationOnce error: $e');
  }
}

bool isCustomServerConfigActive() {
  try {
    final id = bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim();
    final relay = bind.mainGetOptionSync(key: 'relay-server').trim();
    final api = bind.mainGetOptionSync(key: 'api-server').trim();
    final key = bind.mainGetOptionSync(key: 'key').trim();
    return id.isNotEmpty || relay.isNotEmpty || api.isNotEmpty || key.isNotEmpty;
  } catch (_) {
    return false;
  }
}

ServerConfig _loadSavedCustomServerConfig() {
  try {
    final raw = bind.getLocalFlutterOption(k: kUuCustomServerConfigOpt).trim();
    if (raw.isNotEmpty) {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return ServerConfig(
        idServer: (map['idServer'] ?? '').toString(),
        relayServer: (map['relayServer'] ?? '').toString(),
        apiServer: (map['apiServer'] ?? '').toString(),
        key: (map['key'] ?? '').toString(),
      );
    }
  } catch (_) {}
  return ServerConfig(idServer: '', relayServer: '', apiServer: '', key: '');
}

Future<void> _saveCustomServerConfig(ServerConfig config) async {
  await bind.setLocalFlutterOption(
    k: kUuCustomServerConfigOpt,
    v: jsonEncode({
      'idServer': config.idServer.trim(),
      'relayServer': config.relayServer.trim(),
      'apiServer': config.apiServer.trim(),
      'key': config.key.trim(),
    }),
  );
}

void showServerSettingsWithValue(
    ServerConfig serverConfig,
    OverlayDialogManager dialogManager,
    void Function(VoidCallback)? upSetState) async {
  const labelWidth = 120.0;
  const labelSpacing = 8.0;
  var isInProgress = false;

  final initialIsCustom = serverConfig.idServer.trim().isNotEmpty ||
      serverConfig.relayServer.trim().isNotEmpty ||
      serverConfig.apiServer.trim().isNotEmpty ||
      serverConfig.key.trim().isNotEmpty;
  final RxBool useCustomRx = initialIsCustom.obs;
  final RxBool isInProgressRx = false.obs;

  final savedCustom = initialIsCustom
      ? serverConfig
      : _loadSavedCustomServerConfig();

  final idCtrl = TextEditingController(text: savedCustom.idServer);
  final relayCtrl = TextEditingController(text: savedCustom.relayServer);
  final apiCtrl = TextEditingController(text: savedCustom.apiServer);
  final keyCtrl = TextEditingController(text: savedCustom.key);

  RxString idServerMsg = ''.obs;
  RxString relayServerMsg = ''.obs;
  RxString apiServerMsg = ''.obs;

  final controllers = [idCtrl, relayCtrl, apiCtrl, keyCtrl];
  final errMsgs = [
    idServerMsg,
    relayServerMsg,
    apiServerMsg,
  ];

  dialogManager.show((setState, close, context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase()
            .startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').toLowerCase().startsWith('zh') ||
        bind.mainGetLocalOption(key: 'lang').isEmpty;

    Future<bool> submit() async {
      final useCustom = useCustomRx.value;
      idServerMsg.value = '';
      relayServerMsg.value = '';
      apiServerMsg.value = '';
      final customCfg = ServerConfig(
        idServer: idCtrl.text.trim(),
        relayServer: relayCtrl.text.trim(),
        apiServer: apiCtrl.text.trim(),
        key: keyCtrl.text.trim(),
      );
      if (useCustom && customCfg.idServer.isEmpty) {
        idServerMsg.value =
            isZh ? '请输入自定义 ID 服务器地址' : 'Please enter ID Server';
        return false;
      }
      isInProgressRx.value = true;
      if (useCustom ||
          customCfg.idServer.isNotEmpty ||
          customCfg.relayServer.isNotEmpty ||
          customCfg.apiServer.isNotEmpty ||
          customCfg.key.isNotEmpty) {
        await _saveCustomServerConfig(customCfg);
      }
      final targetCfg = useCustom
          ? customCfg
          : ServerConfig(idServer: '', relayServer: '', apiServer: '', key: '');
      bool ret = await setServerConfig(
        null,
        errMsgs,
        targetCfg,
      );
      if (ret) {
        await bind.setLocalFlutterOption(
          k: kUuServerModeOpt,
          v: useCustom ? 'custom' : 'builtin',
        );
      }
      isInProgressRx.value = false;
      return ret;
    }

    Widget buildField(
        String label, TextEditingController controller, String errorMsg,
        {String? Function(String?)? validator, bool autofocus = false}) {
      if (isDesktop || isWeb) {
        return Row(
          children: [
            SizedBox(
              width: labelWidth,
              child: Text(label),
            ),
            SizedBox(width: labelSpacing),
            Expanded(
              child: serverSettingsTextFormField(
                label: label,
                controller: controller,
                errorMsg: errorMsg,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                showLabelText: false,
                validator: validator,
                autofocus: autofocus,
              ).workaroundFreezeLinuxMint(),
            ),
          ],
        );
      }

      return serverSettingsTextFormField(
        label: label,
        controller: controller,
        errorMsg: errorMsg,
        validator: validator,
      ).workaroundFreezeLinuxMint();
    }

    return CustomAlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(translate('ID/Relay Server'))),
          Obx(() => useCustomRx.value
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: ServerConfigImportExportWidgets(controllers, errMsgs),
                )
              : const SizedBox.shrink()),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Form(
          child: Obx(() {
            final useCustom = useCustomRx.value;
            final isInProgress = isInProgressRx.value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF141821)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF252D3D)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isZh ? '启用自定义服务器' : 'Use Custom Server',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context)
                                    .textTheme
                                    .bodyLarge
                                    ?.color,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              useCustom
                                  ? (isZh
                                      ? '已开启：将使用下方自定义的 ID/中继服务器'
                                      : 'Enabled: using custom server below')
                                  : (isZh
                                      ? '已关闭：默认使用内置服务器，自定义配置会独立保留'
                                      : 'Disabled: using built-in server by default'),
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Switch(
                        value: useCustom,
                        onChanged: (v) {
                          useCustomRx.value = v;
                        },
                      ),
                    ],
                  ),
                ),
                if (useCustom) ...[
                  const SizedBox(height: 14),
                  buildField(translate('ID Server'), idCtrl, idServerMsg.value),
                  SizedBox(height: 8),
                  if (!isIOS && !isWeb) ...[
                    buildField(translate('Relay Server'), relayCtrl,
                        relayServerMsg.value),
                    SizedBox(height: 8),
                  ],
                  buildField(
                    translate('API Server'),
                    apiCtrl,
                    apiServerMsg.value,
                    validator: (v) {
                      if (v != null && v.isNotEmpty) {
                        if (!(v.startsWith('http://') ||
                            v.startsWith("https://"))) {
                          return translate("invalid_http");
                        }
                      }
                      return null;
                    },
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start:
                          isDesktop || isWeb ? labelWidth + labelSpacing : 0,
                    ),
                    child: ApiServerWarning(
                      controller: apiCtrl,
                      idController: idCtrl,
                      message: translate('api_server_connection_tip'),
                      emptyMessage: translate('api_server_empty_tip'),
                    ),
                  ),
                  SizedBox(height: 8),
                  buildField('Key', keyCtrl, ''),
                ],
                if (isInProgress)
                  Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(),
                  ),
              ],
            );
          }),
        ),
      ),
      actions: [
        dialogButton('Cancel', onPressed: () {
          FocusManager.instance.primaryFocus?.unfocus();
          close();
        }, isOutline: true),
        dialogButton(
          'OK',
          onPressed: () async {
            final useCustom = useCustomRx.value;
            final configChanged = useCustom != initialIsCustom ||
                (useCustom &&
                    (idCtrl.text.trim() != serverConfig.idServer.trim() ||
                        relayCtrl.text.trim() !=
                            serverConfig.relayServer.trim() ||
                        apiCtrl.text.trim() != serverConfig.apiServer.trim() ||
                        keyCtrl.text.trim() != serverConfig.key.trim()));
            if (await submit()) {
              FocusManager.instance.primaryFocus?.unfocus();
              close();
              if (configChanged) {
                showVantToast(
                  isZh
                      ? (useCustom
                          ? '已切换为自定义服务器并生效'
                          : '已切换为内置服务器并生效')
                      : 'Server configuration updated',
                  icon: Icons.check_circle_outline_rounded,
                );
              } else {
                showToast(translate('Successful'));
              }
              upSetState?.call(() {});
            } else {
              showToast(translate('Failed'));
            }
          },
        ),
      ],
    );
  });
}

TextFormField serverSettingsTextFormField({
  required String label,
  required TextEditingController controller,
  required String errorMsg,
  String? Function(String?)? validator,
  bool autofocus = false,
  bool showLabelText = true,
  EdgeInsetsGeometry? contentPadding,
}) {
  return TextFormField(
    controller: controller,
    decoration: InputDecoration(
      labelText: showLabelText ? label : null,
      errorText: errorMsg.isEmpty ? null : errorMsg,
      contentPadding: contentPadding,
    ),
    validator: validator,
    autofocus: autofocus,
    keyboardType: TextInputType.visiblePassword,
    textCapitalization: TextCapitalization.none,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    enableIMEPersonalizedLearning: false,
    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
  );
}

void setPrivacyModeDialog(
  OverlayDialogManager dialogManager,
  List<TToggleMenu> privacyModeList,
  RxString privacyModeState,
) async {
  dialogManager.dismissAll();
  dialogManager.show((setState, close, context) {
    return CustomAlertDialog(
      title: Text(translate('Privacy mode')),
      content: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: privacyModeList
              .map((value) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: value.child,
                    value: value.value,
                    onChanged: value.onChanged,
                  ))
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}
