import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class ReleaseHubUpdateInfo {
  final String latestVersion;
  final int latestVersionCode;
  final String releaseNotes;
  final String downloadUrl;
  final String fileName;
  final int fileSize;
  final String sha256;
  final String silentArgs;
  final bool forceUpdate;

  const ReleaseHubUpdateInfo({
    required this.latestVersion,
    required this.latestVersionCode,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.fileName,
    required this.fileSize,
    required this.sha256,
    required this.silentArgs,
    required this.forceUpdate,
  });
}

class ReleaseHubUpdater {
  static const String baseUrl = 'https://upgrade.six01.cn';
  static const String appKey = 'rustdesk';
  static const String channel = 'stable';

  static final Rxn<ReleaseHubUpdateInfo> latestUpdate =
      Rxn<ReleaseHubUpdateInfo>();

  static Future<ReleaseHubUpdateInfo?>? _cachedCheck;

  static int computeVersionCode(String version) {
    final clean = version.split('+').first.split('-').first.trim();
    final parts = clean.split('.');
    final major = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0;
    final minor = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final patch = parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0;
    return major * 10000 + minor * 100 + patch;
  }

  static String _currentPlatform() {
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'windows';
  }

  static String _currentArch() {
    if (Platform.isAndroid) return 'arm64-v8a';
    return 'amd64';
  }

  static Directory _windowsUpdateDir() {
    final localAppData = Platform.environment['LOCALAPPDATA'] ??
        Directory.systemTemp.path;
    return Directory('$localAppData\\RustDesk\\update');
  }

  /// Remove leftover installer binaries after a completed update.
  static Future<void> cleanUpdateCache() async {
    if (!Platform.isWindows) return;
    try {
      final dir = _windowsUpdateDir();
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File && entity.path.toLowerCase().endsWith('.exe')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  static Future<ReleaseHubUpdateInfo?> checkUpdate({bool force = false}) {
    if (!force && _cachedCheck != null) {
      return _cachedCheck!;
    }
    _cachedCheck = _doCheck();
    return _cachedCheck!;
  }

  static Future<ReleaseHubUpdateInfo?> _doCheck() async {
    try {
      final pkg = await PackageInfo.fromPlatform();
      final version = pkg.version.isNotEmpty ? pkg.version : '1.5.9';
      final versionCode = computeVersionCode(version);
      final uri = Uri.parse('$baseUrl/api/v1/updates/check').replace(
        queryParameters: {
          'app_key': appKey,
          'platform': _currentPlatform(),
          'arch': _currentArch(),
          'channel': channel,
          'version_code': versionCode.toString(),
          'version': version,
        },
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body);
      if (body is! Map<String, dynamic> || body['code'] != 0) return null;
      final data = body['data'];
      if (data is! Map<String, dynamic>) return null;
      if (data['has_update'] != true) {
        latestUpdate.value = null;
        return null;
      }
      final downloadUrl = (data['download_url'] ?? '').toString().trim();
      final latestVersion = (data['latest_version'] ?? '').toString().trim();
      if (downloadUrl.isEmpty || latestVersion.isEmpty) return null;
      final extra = data['extra'] is Map<String, dynamic>
          ? data['extra'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final silentArgs = (extra['silent_args'] ?? '/S').toString().trim();
      final info = ReleaseHubUpdateInfo(
        latestVersion: latestVersion,
        latestVersionCode: (data['latest_version_code'] is int)
            ? data['latest_version_code'] as int
            : computeVersionCode(latestVersion),
        releaseNotes: (data['release_notes'] ?? '').toString().trim(),
        downloadUrl: downloadUrl,
        fileName: (data['file_name'] ?? 'rustdesk-$latestVersion-setup.exe')
            .toString()
            .trim(),
        fileSize: (data['file_size'] is int) ? data['file_size'] as int : 0,
        sha256: (data['sha256'] ?? '').toString().trim().toLowerCase(),
        silentArgs: silentArgs.isNotEmpty ? silentArgs : '/S',
        forceUpdate: data['force_update'] == true,
      );
      latestUpdate.value = info;
      return info;
    } catch (_) {
      return null;
    }
  }

  /// Compute SHA-256 of a local file on Windows using built-in certutil.
  static Future<String?> _computeWindowsSha256(String filePath) async {
    final res = await Process.run(
      'certutil',
      ['-hashfile', filePath, 'SHA256'],
      runInShell: false,
    );
    if (res.exitCode != 0) return null;
    final lines = res.stdout
        .toString()
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    for (final line in lines) {
      final compact = line.replaceAll(' ', '').toLowerCase();
      if (compact.length == 64 && RegExp(r'^[0-9a-f]{64}$').hasMatch(compact)) {
        return compact;
      }
    }
    return null;
  }

  /// In-app download + SHA-256 verification + silent NSIS installation on Windows.
  static Future<void> downloadAndSilentInstall(
    ReleaseHubUpdateInfo info, {
    required void Function(int received, int total, String stage) onProgress,
    required bool Function() isCancelled,
  }) async {
    if (!Platform.isWindows) {
      final uri = Uri.tryParse(info.downloadUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    final uri = Uri.tryParse(info.downloadUrl);
    if (uri == null || uri.scheme != 'https') {
      throw Exception('更新下载地址无效');
    }

    final dir = _windowsUpdateDir();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    await cleanUpdateCache();

    final targetFile = File('${dir.path}\\rustdesk-setup.exe');
    final client = http.Client();
    IOSink? sink;
    try {
      onProgress(0, info.fileSize, '正在连接更新服务器...');
      final req = http.Request('GET', uri);
      final resp = await client.send(req).timeout(const Duration(seconds: 20));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('下载失败（HTTP ${resp.statusCode}）');
      }

      final total = (resp.contentLength != null && resp.contentLength! > 0)
          ? resp.contentLength!
          : info.fileSize;
      final fileSink = targetFile.openWrite();
      sink = fileSink;
      var received = 0;
      await for (final chunk in resp.stream) {
        if (isCancelled()) {
          await fileSink.close();
          sink = null;
          if (await targetFile.exists()) {
            await targetFile.delete();
          }
          return;
        }
        fileSink.add(chunk);
        received += chunk.length;
        onProgress(received, total, '正在下载更新包...');
      }
      await fileSink.flush();
      await fileSink.close();
      sink = null;

      if (received <= 0) {
        throw Exception('下载到的安装包为空');
      }

      if (info.sha256.length == 64) {
        onProgress(received, total, '正在校验安装包完整性...');
        final actual = await _computeWindowsSha256(targetFile.path);
        if (actual == null || actual != info.sha256.toLowerCase()) {
          if (await targetFile.exists()) {
            await targetFile.delete();
          }
          throw Exception('安装包 SHA-256 校验未通过，已取消安装');
        }
      }

      if (isCancelled()) return;

      onProgress(received, total, '正在启动静默安装，请允许管理员权限...');
      try {
        await const MethodChannel('org.rustdesk.rustdesk/host').invokeMethod(
          'launchInstaller',
          {
            'path': targetFile.path,
            'args': info.silentArgs,
          },
        );
      } on PlatformException catch (e) {
        throw Exception('未能启动安装程序（可能取消了管理员授权）：${e.message ?? e.code}');
      }

      onProgress(received, total, '安装程序已启动，正在退出当前版本...');
      await Future.delayed(const Duration(milliseconds: 250));
      try {
        await const MethodChannel('org.rustdesk.rustdesk/host')
            .invokeMethod('quitApp');
      } catch (_) {
        exit(0);
      }
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }
}

/// Show a UU Remote-style in-app update dialog with progress bar and silent restart.
Future<void> showUuUpdateDialog(
  BuildContext context,
  ReleaseHubUpdateInfo info,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !info.forceUpdate,
    builder: (ctx) => _UuUpdateDialog(info: info),
  );
}

class _UuUpdateDialog extends StatefulWidget {
  final ReleaseHubUpdateInfo info;

  const _UuUpdateDialog({required this.info});

  @override
  State<_UuUpdateDialog> createState() => _UuUpdateDialogState();
}

class _UuUpdateDialogState extends State<_UuUpdateDialog> {
  bool _downloading = false;
  bool _cancelled = false;
  int _received = 0;
  int _total = 0;
  String _stage = '';
  String? _error;

  String _formatMb(int bytes) {
    return (bytes / (1024 * 1024)).toStringAsFixed(1);
  }

  Future<void> _startUpdate() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _cancelled = false;
      _received = 0;
      _total = widget.info.fileSize;
      _stage = '准备下载...';
      _error = null;
    });

    try {
      await ReleaseHubUpdater.downloadAndSilentInstall(
        widget.info,
        onProgress: (received, total, stage) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
            _stage = stage;
          });
        },
        isCancelled: () => _cancelled || !mounted,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF171C27) : Colors.white;
    final notesBg =
        isDark ? const Color(0xFF11151F) : const Color(0xFFF5F7FA);
    final textPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent =
        isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB);
    final progress = (_total > 0) ? (_received / _total).clamp(0.0, 1.0) : null;

    final notesText = widget.info.releaseNotes.isNotEmpty
        ? widget.info.releaseNotes
        : '- 优化产品体验，提升稳定性\n- 修复已知问题';

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        width: 500,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.45 : 0.16),
              blurRadius: 32,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // Soft pastel top gradient matching UU Remote update modal
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 148,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            const Color(0xFF1E2B4A).withOpacity(0.8),
                            const Color(0xFF282047).withOpacity(0.55),
                            bgColor,
                          ]
                        : const [
                            Color(0xFFEAF3FF),
                            Color(0xFFF0ECFF),
                            Colors.white,
                          ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 30, 32, 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header with rocket emblem + title + subtitle
                  Row(
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              accent.withOpacity(0.18),
                              accent.withOpacity(0.06),
                            ],
                          ),
                        ),
                        child: Icon(
                          Icons.rocket_launch_rounded,
                          size: 32,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '有新的版本发布',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '请更新到新版本 ${widget.info.latestVersion}',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),

                  // Scrollable changelog box
                  Container(
                    width: double.infinity,
                    height: 152,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: notesBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        notesText,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.65,
                          color: textSecondary,
                        ),
                      ),
                    ),
                  ),

                  // Progress bar / error feedback
                  if (_downloading) ...[
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _stage,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: textSecondary,
                            ),
                          ),
                        ),
                        if (_total > 0)
                          Text(
                            '${_formatMb(_received)} / ${_formatMb(_total)} MB (${((progress ?? 0) * 100).toStringAsFixed(0)}%)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: accent,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        backgroundColor: accent.withOpacity(0.14),
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFEF4444),
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),

                  // Action buttons matching UU Remote
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 170,
                        height: 40,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          onPressed: _downloading ? null : _startUpdate,
                          child: Text(
                            _downloading
                                ? '正在更新...'
                                : (_error != null ? '重试更新' : '下载并重启更新'),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      if (!widget.info.forceUpdate) ...[
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 170,
                          height: 40,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              backgroundColor: isDark
                                  ? const Color(0xFF232B3D)
                                  : const Color(0xFFE8F1FF),
                              foregroundColor:
                                  isDark ? textPrimary : accent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: () {
                              _cancelled = true;
                              Navigator.of(context).pop();
                            },
                            child: Text(
                              _downloading ? '取消下载' : '稍后再说',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReleaseHubUpdateBanner extends StatefulWidget {
  const ReleaseHubUpdateBanner({Key? key}) : super(key: key);

  @override
  State<ReleaseHubUpdateBanner> createState() => _ReleaseHubUpdateBannerState();
}

class _ReleaseHubUpdateBannerState extends State<ReleaseHubUpdateBanner> {
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    ReleaseHubUpdater.checkUpdate();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final info = ReleaseHubUpdater.latestUpdate.value;
      if (info == null || (_dismissed && !info.forceUpdate)) {
        return const SizedBox.shrink();
      }
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1E3A8A),
              Color(0xFF2563EB),
            ],
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.rocket_launch_rounded,
                color: Colors.white, size: 17),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '发现新版本 v${info.latestVersion}，支持应用内一键静默更新',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 28,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF2563EB),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                onPressed: () => showUuUpdateDialog(context, info),
                child: const Text(
                  '立即更新',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            if (!info.forceUpdate) ...[
              const SizedBox(width: 6),
              InkWell(
                onTap: () => setState(() => _dismissed = true),
                child: const Icon(Icons.close, color: Colors.white70, size: 16),
              ),
            ],
          ],
        ),
      );
    });
  }
}
