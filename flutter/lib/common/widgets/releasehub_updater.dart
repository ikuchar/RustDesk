import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class ReleaseHubUpdateInfo {
  final String latestVersion;
  final int latestVersionCode;
  final String releaseNotes;
  final String downloadUrl;
  final bool forceUpdate;

  const ReleaseHubUpdateInfo({
    required this.latestVersion,
    required this.latestVersionCode,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.forceUpdate,
  });
}

class ReleaseHubUpdater {
  static const String baseUrl = 'https://upgrade.six01.cn';
  static const String appKey = 'rustdesk';
  static const String channel = 'stable';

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
      final version = pkg.version.isNotEmpty ? pkg.version : '1.5.5';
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
      if (data['has_update'] != true) return null;
      final downloadUrl = (data['download_url'] ?? '').toString().trim();
      final latestVersion = (data['latest_version'] ?? '').toString().trim();
      if (downloadUrl.isEmpty || latestVersion.isEmpty) return null;
      return ReleaseHubUpdateInfo(
        latestVersion: latestVersion,
        latestVersionCode: (data['latest_version_code'] is int)
            ? data['latest_version_code'] as int
            : computeVersionCode(latestVersion),
        releaseNotes: (data['release_notes'] ?? '').toString().trim(),
        downloadUrl: downloadUrl,
        forceUpdate: data['force_update'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

class ReleaseHubUpdateBanner extends StatefulWidget {
  const ReleaseHubUpdateBanner({Key? key}) : super(key: key);

  @override
  State<ReleaseHubUpdateBanner> createState() => _ReleaseHubUpdateBannerState();
}

class _ReleaseHubUpdateBannerState extends State<ReleaseHubUpdateBanner> {
  ReleaseHubUpdateInfo? _info;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    ReleaseHubUpdater.checkUpdate().then((info) {
      if (mounted && info != null) {
        setState(() {
          _info = info;
        });
      }
    });
  }

  Future<void> _openDownload() async {
    final info = _info;
    if (info == null) return;
    final uri = Uri.tryParse(info.downloadUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null || (_dismissed && !info.forceUpdate)) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1E3A8A),
            Color(0xFF1E6BFF),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.system_update_alt_rounded,
                  color: Colors.white, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '发现新版本 v${info.latestVersion}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!info.forceUpdate)
                InkWell(
                  onTap: () => setState(() => _dismissed = true),
                  child: const Icon(Icons.close,
                      color: Colors.white70, size: 16),
                ),
            ],
          ),
          if (info.releaseNotes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                info.releaseNotes,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              height: 28,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: MyTheme.accent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                onPressed: _openDownload,
                child: Text(
                  translate('Download'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
