import 'dart:convert';
import 'dart:io';

class OtaReleaseInfo {
  final String tagName;
  final String versionName;
  final String releaseNotes;
  final String downloadUrl;
  final String htmlUrl;
  final bool hasUpdate;

  const OtaReleaseInfo({
    required this.tagName,
    required this.versionName,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.htmlUrl,
    required this.hasUpdate,
  });
}

/// Checks GitHub Releases API over HTTPS for self-hosted OTA APK updates.
/// Zero startup cost: invoked only when the user taps "Check for Updates".
class OtaUpdateService {
  static const String currentVersion = '1.0.0';
  static const String buildGithubRepo = String.fromEnvironment(
    'GITHUB_REPO',
    defaultValue: '',
  );

  static String cleanVersion(String raw) {
    final trimmed = raw.trim();
    final noPrefix =
        trimmed.toLowerCase().startsWith('v') ? trimmed.substring(1) : trimmed;
    final beforeDash = noPrefix.split('-').first;
    return beforeDash.split('+').first.trim();
  }

  static bool isNewerVersion(String remoteTag, String localVersion) {
    final remoteParts = cleanVersion(remoteTag)
        .split('.')
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    final localParts = cleanVersion(localVersion)
        .split('.')
        .map((s) => int.tryParse(s) ?? 0)
        .toList();

    final maxLen = remoteParts.length > localParts.length
        ? remoteParts.length
        : localParts.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < remoteParts.length ? remoteParts[i] : 0;
      final l = i < localParts.length ? localParts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }
    return false;
  }

  static OtaReleaseInfo parseReleaseJson(
    String rawJson, {
    String localVersion = currentVersion,
  }) {
    final data = jsonDecode(rawJson) as Map<String, dynamic>;
    final tag = (data['tag_name']?.toString() ?? '').trim();
    final body = (data['body']?.toString() ?? '').trim();
    final htmlUrl = (data['html_url']?.toString() ?? '').trim();
    var apkUrl = htmlUrl;

    final assets = data['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is Map<String, dynamic>) {
          final name = (a['name']?.toString() ?? '').toLowerCase();
          final url = (a['browser_download_url']?.toString() ?? '').trim();
          if (name.endsWith('.apk') && url.startsWith('https://')) {
            apkUrl = url;
            if (name == 'slidenotes.apk') break;
          }
        }
      }
    }

    return OtaReleaseInfo(
      tagName: tag,
      versionName: cleanVersion(tag),
      releaseNotes: body,
      downloadUrl: apkUrl,
      htmlUrl: htmlUrl,
      hasUpdate: tag.isNotEmpty && isNewerVersion(tag, localVersion),
    );
  }

  static Future<OtaReleaseInfo> checkLatestRelease(String ownerRepo) async {
    final cleaned = ownerRepo.trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(cleaned)) {
      throw const FormatException('Enter repository as username/repo-name');
    }

    final uri = Uri.https('api.github.com', '/repos/$cleaned/releases/latest');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, 'SlideNotes-Android/$currentVersion');
      final response = await request.close().timeout(const Duration(seconds: 8));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException(
          'GitHub Releases check failed (${response.statusCode})',
          uri: uri,
        );
      }
      return parseReleaseJson(body);
    } finally {
      client.close(force: true);
    }
  }
}
