import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/uu_popup_menu.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

class ClientLockController {
  static const String _kLockHashOpt = 'uu-client-lock-hash';
  static const String _kLockedStateOpt = 'uu-client-locked';
  static const String _kSalt = 'rustdesk_uu_client_lock_v1:';

  static final RxBool locked = false.obs;
  static final RxBool hasPassword = false.obs;
  static bool _initialized = false;

  static void ensureInit() {
    if (_initialized) return;
    _initialized = true;
    try {
      final hash = bind.getLocalFlutterOption(k: _kLockHashOpt).trim();
      hasPassword.value = hash.isNotEmpty;
      final wasLocked = bind.getLocalFlutterOption(k: _kLockedStateOpt) == 'Y';
      locked.value = wasLocked && hasPassword.value;
    } catch (_) {
      hasPassword.value = false;
      locked.value = false;
    }
  }

  static String _hashPassword(String raw) {
    final bytes = utf8.encode('$_kSalt$raw');
    // Deterministic 64-bit FNV-1a + salted base64 digest (no extra dependency).
    int h1 = 0x811c9dc5;
    int h2 = 0x9e3779b9;
    for (final b in bytes) {
      h1 ^= b;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 ^= (b + 0x55);
      h2 = (h2 * 0x85ebca6b) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static bool verifyPassword(String input) {
    ensureInit();
    final saved = bind.getLocalFlutterOption(k: _kLockHashOpt).trim();
    if (saved.isEmpty) return false;
    return _hashPassword(input) == saved;
  }

  static Future<void> setPassword(String password) async {
    ensureInit();
    final hashed = _hashPassword(password);
    await bind.setLocalFlutterOption(k: _kLockHashOpt, v: hashed);
    hasPassword.value = true;
  }

  static Future<void> clearPassword() async {
    ensureInit();
    await bind.setLocalFlutterOption(k: _kLockHashOpt, v: '');
    await bind.setLocalFlutterOption(k: _kLockedStateOpt, v: '');
    hasPassword.value = false;
    locked.value = false;
  }

  static Future<void> lock() async {
    ensureInit();
    if (!hasPassword.value) return;
    await bind.setLocalFlutterOption(k: _kLockedStateOpt, v: 'Y');
    locked.value = true;
  }

  static Future<void> unlock() async {
    ensureInit();
    await bind.setLocalFlutterOption(k: _kLockedStateOpt, v: '');
    locked.value = false;
  }
}

bool _isZh(BuildContext context) {
  final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
  if (lang.toLowerCase().startsWith('zh')) return true;
  final opt = bind.mainGetLocalOption(key: 'lang').toLowerCase();
  return opt.startsWith('zh') || opt.isEmpty;
}

String _maskAccountOrId() {
  final rawUser = gFFI.userModel.userName.value.trim();
  if (rawUser.isNotEmpty) {
    if (rawUser.length >= 7) {
      return '${rawUser.substring(0, 3)}******${rawUser.substring(rawUser.length - 2)}';
    }
    if (rawUser.length >= 3) {
      return '${rawUser[0]}***${rawUser[rawUser.length - 1]}';
    }
    return rawUser;
  }
  final id = gFFI.serverModel.serverId.text.trim();
  if (id.isNotEmpty) return formatID(id);
  return '';
}

Future<bool> showSetClientLockPasswordDialog(
  BuildContext context, {
  bool lockAfterSave = true,
}) async {
  final isZh = _isZh(context);
  final p1 = TextEditingController();
  final p2 = TextEditingController();
  final f1 = FocusNode();
  final f2 = FocusNode();
  bool obscure1 = true;
  bool obscure2 = true;
  String? errorMsg;

  Future.delayed(const Duration(milliseconds: 100), () {
    if (f1.canRequestFocus) f1.requestFocus();
  });

  final saved = await gFFI.dialogManager.show<bool>((setState, close, ctx) {
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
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
        filled: true,
        fillColor: inputFill,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        prefixIcon: Padding(
          padding: const EdgeInsets.all(11),
          child: UuSvgIcon('lock', size: 16, color: muted),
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

    Future<void> submit() async {
      final v1 = p1.text.trim();
      final v2 = p2.text.trim();
      if (v1.length < 4) {
        setState(() => errorMsg =
            isZh ? '锁定密码至少需要 4 位字符' : 'Password must be at least 4 characters');
        f1.requestFocus();
        return;
      }
      if (v1 != v2) {
        setState(() => errorMsg =
            isZh ? '两次输入的密码不一致' : 'The two passwords do not match');
        f2.requestFocus();
        return;
      }
      await ClientLockController.setPassword(v1);
      if (lockAfterSave) {
        await ClientLockController.lock();
      }
      close(true);
    }

    return CustomAlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 18, 6),
      contentBoxConstraints:
          const BoxConstraints(minWidth: 360, maxWidth: 390),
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
            child: const UuSvgIcon('shield', size: 20, color: MyTheme.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh ? '设置安全锁定密码' : 'Set Security Lock Password',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isZh
                      ? '锁定后需输入此密码才能解锁客户端，不影响远程连接'
                      : 'Required to unlock the client UI without stopping remote access',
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
              controller: p1,
              focusNode: f1,
              obscureText: obscure1,
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\x20-\x7E]')),
              ],
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (errorMsg != null) setState(() => errorMsg = null);
              },
              onSubmitted: (_) => f2.requestFocus(),
              style: const TextStyle(fontSize: 14),
              decoration: fieldDeco(
                isZh ? '请输入锁定密码（至少 4 位）' : 'Enter lock password (min 4 chars)',
                obscure1,
                () => setState(() => obscure1 = !obscure1),
              ),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 12),
            TextField(
              controller: p2,
              focusNode: f2,
              obscureText: obscure2,
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\x20-\x7E]')),
              ],
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (errorMsg != null) setState(() => errorMsg = null);
              },
              onSubmitted: (_) => submit(),
              style: const TextStyle(fontSize: 14),
              decoration: fieldDeco(
                isZh ? '请再次确认锁定密码' : 'Confirm lock password',
                obscure2,
                () => setState(() => obscure2 = !obscure2),
              ),
            ).workaroundFreezeLinuxMint(),
            if (errorMsg != null) ...[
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
                        errorMsg!,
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
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: inputBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => close(false),
                      child: Text(
                        translate('Cancel'),
                        style: TextStyle(
                          fontSize: 13.5,
                          color: Theme.of(ctx).textTheme.bodyMedium?.color,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 40,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: MyTheme.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: submit,
                      child: Text(
                        lockAfterSave
                            ? (isZh ? '保存并立即锁定' : 'Save & Lock')
                            : (isZh ? '保存密码' : translate('OK')),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      onCancel: () => close(false),
      onSubmit: submit,
    );
  });

  p1.dispose();
  p2.dispose();
  f1.dispose();
  f2.dispose();

  if (saved == true) {
    showVantToast(
      lockAfterSave
          ? (isZh ? '客户端已锁定' : 'Client locked')
          : (isZh ? '锁定密码已保存' : 'Lock password saved'),
      icon: Icons.check_circle_outline_rounded,
    );
  }
  return saved == true;
}

Future<bool> showUnlockClientDialog(BuildContext context) async {
  final isZh = _isZh(context);
  final controller = TextEditingController();
  final focusNode = FocusNode();
  bool obscure = true;
  String? errorMsg;

  Future.delayed(const Duration(milliseconds: 100), () {
    if (focusNode.canRequestFocus) focusNode.requestFocus();
  });

  final ok = await gFFI.dialogManager.show<bool>((setState, close, ctx) {
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    final inputFill =
        isDark ? const Color(0xFF141821) : const Color(0xFFF6F8FC);
    final inputBorder =
        isDark ? const Color(0xFF262E3E) : const Color(0xFFE2E8F0);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    Future<void> submit() async {
      final val = controller.text.trim();
      if (val.isEmpty) {
        setState(() => errorMsg =
            isZh ? '请输入锁定密码' : 'Please enter lock password');
        focusNode.requestFocus();
        return;
      }
      if (!ClientLockController.verifyPassword(val)) {
        setState(() => errorMsg =
            isZh ? '锁定密码错误，请重试' : 'Incorrect password, please try again');
        controller.selection =
            TextSelection(baseOffset: 0, extentOffset: controller.text.length);
        focusNode.requestFocus();
        return;
      }
      await ClientLockController.unlock();
      close(true);
    }

    return CustomAlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 18, 6),
      contentBoxConstraints:
          const BoxConstraints(minWidth: 340, maxWidth: 370),
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: MyTheme.accent.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child:
                const UuSvgIcon('lock-open', size: 18, color: MyTheme.accent),
          ),
          const SizedBox(width: 12),
          Text(
            isZh ? '解锁客户端' : 'Unlock Client',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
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
              controller: controller,
              focusNode: focusNode,
              obscureText: obscure,
              keyboardType: TextInputType.visiblePassword,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\x20-\x7E]')),
              ],
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (errorMsg != null) setState(() => errorMsg = null);
              },
              onSubmitted: (_) => submit(),
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: isZh ? '请输入安全锁定密码' : 'Enter lock password',
                hintStyle:
                    TextStyle(fontSize: 13.5, color: muted.withOpacity(0.8)),
                filled: true,
                fillColor: inputFill,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(11),
                  child: UuSvgIcon('lock', size: 16, color: muted),
                ),
                suffixIcon: IconButton(
                  splashRadius: 16,
                  icon: UuSvgIcon(
                    obscure ? 'eye-off' : 'eye',
                    size: 16,
                    color: muted,
                  ),
                  onPressed: () => setState(() => obscure = !obscure),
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
                  borderSide:
                      const BorderSide(color: MyTheme.accent, width: 1.5),
                ),
              ),
            ).workaroundFreezeLinuxMint(),
            if (errorMsg != null) ...[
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
                        errorMsg!,
                        style: const TextStyle(
                            fontSize: 12.5, color: Color(0xFFEF4444)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              height: 40,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MyTheme.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: submit,
                child: Text(
                  isZh ? '立即解锁' : 'Unlock Now',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      onCancel: () => close(false),
      onSubmit: submit,
    );
  });

  controller.dispose();
  focusNode.dispose();

  if (ok == true) {
    showVantToast(
      isZh ? '客户端已解锁' : 'Client unlocked',
      icon: Icons.check_circle_outline_rounded,
    );
  }
  return ok == true;
}

class UuClientLockScreen extends StatelessWidget {
  const UuClientLockScreen({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = _isZh(context);
    final titleColor =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final subColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final identity = _maskAccountOrId();

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [
                  Color(0xFF0F1522),
                  Color(0xFF131D31),
                  Color(0xFF101726),
                ]
              : const [
                  Color(0xFFF7FAFF),
                  Color(0xFFEAF2FF),
                  Color(0xFFF4F8FF),
                ],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Elevated shield + blue padlock badge matching UU Remote reference
              Container(
                width: 96,
                height: 104,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: MyTheme.accent.withOpacity(isDark ? 0.18 : 0.14),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      Icons.shield_rounded,
                      size: 94,
                      color: isDark
                          ? const Color(0xFF1E293B)
                          : Colors.white.withOpacity(0.95),
                    ),
                    Icon(
                      Icons.shield_outlined,
                      size: 94,
                      color: isDark
                          ? Colors.white.withOpacity(0.08)
                          : MyTheme.accent.withOpacity(0.14),
                    ),
                    const Icon(
                      Icons.lock_rounded,
                      size: 36,
                      color: MyTheme.accent,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Text(
                isZh ? '客户端已锁定' : 'Client Locked',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                isZh
                    ? '防止客户端设置被修改，保障数据与使用安全'
                    : 'Prevents unauthorized changes to client settings and data',
                style: TextStyle(
                  fontSize: 13.5,
                  color: subColor,
                ),
              ),
              if (identity.isNotEmpty) ...[
                const SizedBox(height: 40),
                Text(
                  identity,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 18),
              ] else
                const SizedBox(height: 36),
              SizedBox(
                width: 240,
                height: 42,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: MyTheme.accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  onPressed: () => showUnlockClientDialog(context),
                  child: Text(
                    isZh ? '立即解锁' : 'Unlock Now',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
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

Future<void> showUuAccountCardPopover({
  required BuildContext context,
  required RenderBox anchorBox,
}) {
  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (overlay == null) return Future.value();

  final topLeft = anchorBox.localToGlobal(Offset.zero, ancestor: overlay);
  final anchorRect = topLeft & anchorBox.size;

  return Navigator.of(context, rootNavigator: true).push(
    _UuAccountCardRoute(
      anchorRect: anchorRect,
      overlaySize: overlay.size,
    ),
  );
}

class _UuAccountCardRoute extends PopupRoute<void> {
  final Rect anchorRect;
  final Size overlaySize;

  _UuAccountCardRoute({
    required this.anchorRect,
    required this.overlaySize,
  });

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 110);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    const double cardWidth = 272;
    final left = (anchorRect.right - cardWidth)
        .clamp(10.0, overlaySize.width - cardWidth - 10.0);
    final top = (anchorRect.bottom + 8).clamp(10.0, overlaySize.height - 260);
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.04),
                end: Offset.zero,
              ).animate(curved),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
                alignment: Alignment.topRight,
                child: RepaintBoundary(
                  child: Material(
                    color: Colors.transparent,
                    child: _UuAccountCardContent(
                      width: cardWidth,
                      onClose: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UuAccountCardContent extends StatelessWidget {
  final double width;
  final VoidCallback onClose;

  const _UuAccountCardContent({
    required this.width,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = _isZh(context);
    final bgColor = isDark ? const Color(0xFF1A202C) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF2D3748) : const Color(0xFFE2E8F0);
    final dividerColor =
        isDark ? const Color(0xFF2A3242) : const Color(0xFFECEFF4);
    final textPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Obx(() {
      final userName = gFFI.userModel.userName.value.trim();
      final loggedIn = userName.isNotEmpty;
      final rawDisplay = gFFI.userModel.displayName.value.trim();
      final displayName = loggedIn
          ? (rawDisplay.isNotEmpty ? rawDisplay : userName)
          : (isZh ? '未登录账号' : 'Not signed in');
      final subHandle = loggedIn
          ? gFFI.userModel.accountLabelWithHandle
          : (isZh ? '登录后同步管理名下设备' : 'Sign in to sync your devices');
      final initial = displayName.isNotEmpty
          ? displayName.substring(0, 1).toUpperCase()
          : 'U';
      final syncedCount = gFFI.abModel.peersModel.peers.length +
          gFFI.groupModel.peersModel.peers.length;

      return Container(
        width: width,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor, width: 1),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withOpacity(0.45)
                  : const Color(0xFF0F172A).withOpacity(0.12),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: isDark
                  ? Colors.black.withOpacity(0.25)
                  : const Color(0xFF0F172A).withOpacity(0.05),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            const Color(0xFF1F2A40),
                            const Color(0xFF1A202C),
                          ]
                        : [
                            const Color(0xFFF0F6FF),
                            Colors.white,
                          ],
                  ),
                ),
                child: Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: loggedIn
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF2563EB),
                                      Color(0xFF3B82F6),
                                    ],
                                  )
                                : null,
                            color: loggedIn
                                ? null
                                : (isDark
                                    ? const Color(0xFF262E3E)
                                    : const Color(0xFFE8EEF7)),
                          ),
                          alignment: Alignment.center,
                          child: loggedIn
                              ? Text(
                                  initial,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                )
                              : UuSvgIcon(
                                  'user',
                                  size: 20,
                                  color: textSecondary,
                                ),
                        ),
                        if (loggedIn)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF10B981),
                                border: Border.all(color: bgColor, width: 2),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: textPrimary,
                                  ),
                                ),
                              ),
                              if (loggedIn) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981)
                                        .withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    isZh ? '在线' : 'Online',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subHandle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: dividerColor),
              if (!loggedIn)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: SizedBox(
                    height: 38,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: MyTheme.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      onPressed: () {
                        onClose();
                        loginDialog();
                      },
                      child: Text(
                        isZh ? '立即登录' : translate('Login'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF141821)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            UuSvgIcon('laptop',
                                size: 15, color: textSecondary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isZh ? '已同步账号设备' : 'Synced devices',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: textSecondary,
                                ),
                              ),
                            ),
                            Text(
                              '$syncedCount',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      _AccountCardActionRow(
                        label: isZh ? '退出登录' : translate('Logout'),
                        icon: Icons.logout_rounded,
                        color: const Color(0xFFEF4444),
                        isDark: isDark,
                        onTap: () {
                          onClose();
                          logOutConfirmDialog();
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}

class _AccountCardActionRow extends StatefulWidget {
  final String label;
  final IconData icon;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  const _AccountCardActionRow({
    required this.label,
    required this.icon,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_AccountCardActionRow> createState() => _AccountCardActionRowState();
}

class _AccountCardActionRowState extends State<_AccountCardActionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hoverBg = widget.isDark
        ? Colors.white.withOpacity(0.08)
        : const Color(0xFFFEE2E2).withOpacity(0.55);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered ? hoverBg : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 16, color: widget.color),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: widget.color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
