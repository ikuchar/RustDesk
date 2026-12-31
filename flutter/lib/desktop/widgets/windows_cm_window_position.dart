import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

int _cmBoundsAnimToken = 0;
bool _cmMinSizeConfigured = false;
const MethodChannel _kCmHostChannel =
    MethodChannel('org.rustdesk.rustdesk/host');

Future<void> _ensureCmMinSize() async {
  if (_cmMinSizeConfigured) return;
  _cmMinSizeConfigured = true;
  try {
    await _kCmHostChannel.invokeMethod('setCmPopupMode');
    await windowManager.setMinimumSize(const Size(32, 32));
  } catch (e) {
    debugPrint('Failed to set CM popup mode / minimum size: $e');
  }
}

Future<bool> _setNativeCmBounds(Size size) async {
  try {
    await _kCmHostChannel.invokeMethod('setCmWindowBounds', {
      'width': size.width,
      'height': size.height,
    });
    return true;
  } catch (e) {
    debugPrint('Failed to set native CM window bounds: $e');
    return false;
  }
}

Future<void> _applyCmBounds(Size size) async {
  if (await _setNativeCmBounds(size)) return;

  window_size.PlatformWindow? window;
  try {
    window = await window_size.getWindowInfo();
  } catch (e) {
    debugPrint('Failed to get the CM window screen: $e');
  }
  final screen = window?.screen;
  if (window == null || screen == null) {
    await windowManager.setSizeAlignment(size, Alignment.bottomRight);
    return;
  }

  final scaledSize = size * window.scaleFactor;
  await windowManager.setBounds(
    Rect.fromLTWH(
      screen.visibleFrame.right - scaledSize.width,
      screen.visibleFrame.bottom - scaledSize.height,
      scaledSize.width,
      scaledSize.height,
    ),
    ignoreDevicePixelRatio: true,
  );
}

Future<void> setWindowsCmWindowBounds(Size size) async {
  await _ensureCmMinSize();
  _cmBoundsAnimToken++;
  await _applyCmBounds(size);
}

Future<void> animateWindowsCmWindowBounds(Size fromSize, Size toSize) async {
  await _ensureCmMinSize();
  final token = ++_cmBoundsAnimToken;
  if ((fromSize.width - toSize.width).abs() < 1 &&
      (fromSize.height - toSize.height).abs() < 1) {
    await _applyCmBounds(toSize);
    return;
  }

  const steps = 9;
  const stepDelay = Duration(milliseconds: 14);
  for (var i = 1; i <= steps; i++) {
    if (token != _cmBoundsAnimToken) return;
    final t = Curves.easeOutCubic.transform(i / steps);
    final w = lerpDouble(fromSize.width, toSize.width, t)!;
    final h = lerpDouble(fromSize.height, toSize.height, t)!;
    await _applyCmBounds(Size(w, h));
    if (i < steps) {
      await Future.delayed(stepDelay);
    }
  }
  if (token == _cmBoundsAnimToken) {
    await _applyCmBounds(toSize);
  }
}
