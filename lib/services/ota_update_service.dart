import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class OtaReleaseEntry {
  final int versionCode;
  final String versionName;
  final String updatedAt;
  final List<String> points;

  const OtaReleaseEntry({
    required this.versionCode,
    required this.versionName,
    required this.updatedAt,
    required this.points,
  });

  factory OtaReleaseEntry.fromMap(Map<dynamic, dynamic> map) {
    final rawPoints = map['points'];
    final pts = <String>[];
    if (rawPoints is List) {
      for (final p in rawPoints) {
        final s = p.toString().trim();
        if (s.isNotEmpty) pts.add(s);
      }
    }
    return OtaReleaseEntry(
      versionCode: (map['versionCode'] as num?)?.toInt() ?? 0,
      versionName: map['versionName']?.toString() ?? '',
      updatedAt: map['updatedAt']?.toString() ?? '',
      points: pts,
    );
  }
}

class OtaVersionInfo {
  final int currentVersionCode;
  final String currentVersionName;
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String notes;
  final String updatedAt;
  final String mirrorSource;
  final bool hasUpdate;
  final List<OtaReleaseEntry> releases;

  const OtaVersionInfo({
    required this.currentVersionCode,
    required this.currentVersionName,
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.notes,
    required this.updatedAt,
    required this.mirrorSource,
    required this.hasUpdate,
    required this.releases,
  });

  Map<String, dynamic> toMap() {
    return {
      'currentVersionCode': currentVersionCode,
      'currentVersionName': currentVersionName,
      'versionCode': versionCode,
      'versionName': versionName,
      'apkUrl': apkUrl,
      'notes': notes,
      'updatedAt': updatedAt,
      'mirrorSource': mirrorSource,
      'hasUpdate': hasUpdate,
      'releases': releases
          .map((r) => {
                'versionCode': r.versionCode,
                'versionName': r.versionName,
                'updatedAt': r.updatedAt,
                'points': r.points,
              })
          .toList(),
    };
  }

  factory OtaVersionInfo.fromMap(Map<dynamic, dynamic> map) {
    final rawReleases = map['releases'];
    final parsedReleases = <OtaReleaseEntry>[];
    if (rawReleases is List) {
      for (final item in rawReleases) {
        if (item is Map) {
          parsedReleases.add(OtaReleaseEntry.fromMap(item));
        }
      }
    }
    return OtaVersionInfo(
      currentVersionCode: (map['currentVersionCode'] as num?)?.toInt() ?? 1,
      currentVersionName: map['currentVersionName']?.toString() ?? '1.0.0',
      versionCode: (map['versionCode'] as num?)?.toInt() ?? 1,
      versionName: map['versionName']?.toString() ?? '1.0.0',
      apkUrl: map['apkUrl']?.toString() ?? '',
      notes: map['notes']?.toString() ?? '',
      updatedAt: map['updatedAt']?.toString() ?? '',
      mirrorSource: map['mirrorSource']?.toString() ?? 'GitHub',
      hasUpdate: map['hasUpdate'] == true,
      releases: parsedReleases,
    );
  }

  /// Parses raw version.json manifest, filtering strictly to missed releases
  /// (`currentCode < entry.versionCode <= remoteCode`), sorted descending.
  factory OtaVersionInfo.fromManifestJson(
    String rawJson, {
    required int currentVersionCode,
    required String currentVersionName,
    String mirrorSource = 'GitHub',
  }) {
    final obj = jsonDecode(rawJson) as Map<String, dynamic>;
    final remoteCode = (obj['versionCode'] as num?)?.toInt() ?? 0;
    final remoteName = (obj['versionName']?.toString() ?? '1.0.0').trim();
    final apkUrl = (obj['apkUrl']?.toString() ?? '').trim();
    final notes = (obj['notes']?.toString() ?? '').trim();
    final updatedAt = (obj['updatedAt']?.toString() ?? '').trim();

    final missed = <OtaReleaseEntry>[];
    final rawReleases = obj['releases'];
    if (rawReleases is List) {
      for (final item in rawReleases) {
        if (item is Map) {
          final entry = OtaReleaseEntry.fromMap(item);
          if (entry.versionCode > currentVersionCode &&
              entry.versionCode <= remoteCode) {
            missed.add(entry);
          }
        }
      }
    }

    missed.sort((a, b) => b.versionCode.compareTo(a.versionCode));

    if (missed.isEmpty && remoteCode > currentVersionCode) {
      final fallbackPoints = notes
          .split(RegExp(r'[\n•;]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      missed.add(
        OtaReleaseEntry(
          versionCode: remoteCode,
          versionName: remoteName,
          updatedAt: updatedAt,
          points: fallbackPoints.isNotEmpty
              ? fallbackPoints
              : ['New update available (v$remoteName)'],
        ),
      );
    }

    return OtaVersionInfo(
      currentVersionCode: currentVersionCode,
      currentVersionName: currentVersionName,
      versionCode: remoteCode,
      versionName: remoteName,
      apkUrl: apkUrl,
      notes: notes,
      updatedAt: updatedAt,
      mirrorSource: mirrorSource,
      hasUpdate: remoteCode > currentVersionCode,
      releases: missed,
    );
  }
}

sealed class OtaUiState {
  const OtaUiState();
}

class OtaHidden extends OtaUiState {
  const OtaHidden();
}

class OtaChecking extends OtaUiState {
  final String message;
  const OtaChecking({this.message = 'Checking live mirrors...'});
}

class OtaUpToDate extends OtaUiState {
  final OtaVersionInfo info;
  const OtaUpToDate(this.info);
}

class OtaUpdateAvailable extends OtaUiState {
  final OtaVersionInfo info;
  const OtaUpdateAvailable(this.info);
}

class OtaDownloading extends OtaUiState {
  final OtaVersionInfo info;
  final double progress;
  final int percent;
  final double downloadedMb;
  final double totalMb;
  final String mirror;

  const OtaDownloading({
    required this.info,
    required this.progress,
    required this.percent,
    required this.downloadedMb,
    required this.totalMb,
    required this.mirror,
  });
}

class OtaNeedsInstallPermission extends OtaUiState {
  final OtaVersionInfo info;
  const OtaNeedsInstallPermission(this.info);
}

class OtaReadyRestartOrInstall extends OtaUiState {
  final OtaVersionInfo info;
  const OtaReadyRestartOrInstall(this.info);
}

class OtaJustUpdated extends OtaUiState {
  final int versionCode;
  final String versionName;
  const OtaJustUpdated({
    required this.versionCode,
    required this.versionName,
  });
}

class OtaError extends OtaUiState {
  final String message;
  final OtaVersionInfo? lastInfo;
  const OtaError(this.message, {this.lastInfo});
}

abstract class OtaPlatformBridge {
  Stream<Map<dynamic, dynamic>> get events;
  Future<Map<String, dynamic>?> consumeJustUpdated();
  Future<OtaVersionInfo> checkForUpdate({
    String? githubRepo,
    String? liveSiteBaseUrl,
  });
  Future<void> downloadAndInstall(
    OtaVersionInfo info, {
    String? githubRepo,
    String? liveSiteBaseUrl,
  });
  Future<void> openInstallPermissionSettings();
  Future<bool> retryInstallPending();
}

class MethodChannelOtaBridge implements OtaPlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/ota');
  static const EventChannel _events =
      EventChannel('com.arigatolabs.slide_notes/ota_events');

  @override
  Stream<Map<dynamic, dynamic>> get events => _events
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .cast<Map<dynamic, dynamic>>();

  @override
  Future<Map<String, dynamic>?> consumeJustUpdated() async {
    try {
      final res = await _channel.invokeMethod<dynamic>('consumeJustUpdated');
      if (res is Map) return Map<String, dynamic>.from(res);
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
    return null;
  }

  @override
  Future<OtaVersionInfo> checkForUpdate({
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async {
    final res = await _channel.invokeMethod<dynamic>(
      'checkForUpdate',
      {
        'githubRepo': githubRepo,
        'liveSiteBaseUrl': liveSiteBaseUrl,
      },
    );
    if (res is Map) {
      return OtaVersionInfo.fromMap(res);
    }
    throw StateError('Invalid update check response');
  }

  @override
  Future<void> downloadAndInstall(
    OtaVersionInfo info, {
    String? githubRepo,
    String? liveSiteBaseUrl,
  }) async {
    await _channel.invokeMethod<void>(
      'downloadAndInstall',
      {
        'info': info.toMap(),
        'githubRepo': githubRepo,
        'liveSiteBaseUrl': liveSiteBaseUrl,
      },
    );
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    await _channel.invokeMethod<void>('openInstallPermissionSettings');
  }

  @override
  Future<bool> retryInstallPending() async {
    final res = await _channel.invokeMethod<bool>('retryInstallPending');
    return res ?? false;
  }
}

class OtaUpdateController extends ChangeNotifier {
  static const String defaultGithubRepo = String.fromEnvironment(
    'GITHUB_REPO',
    defaultValue: 'kumardevanshu7/SlideNotes',
  );
  static const String defaultLiveSiteUrl = String.fromEnvironment(
    'LIVE_SITE_URL',
    defaultValue: 'https://slidenotes.vercel.app',
  );

  final OtaPlatformBridge _bridge;
  final String githubRepo;
  final String liveSiteBaseUrl;

  OtaUiState _state = const OtaHidden();
  OtaVersionInfo? _availableUpdate;
  OtaVersionInfo? _activeDownloadInfo;
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;
  bool _initialized = false;
  bool _disposed = false;
  bool _userDismissedDialog = false;

  OtaUpdateController({
    OtaPlatformBridge? bridge,
    this.githubRepo = defaultGithubRepo,
    this.liveSiteBaseUrl = defaultLiveSiteUrl,
  }) : _bridge = bridge ?? MethodChannelOtaBridge();

  OtaUiState get state => _state;
  OtaVersionInfo? get availableUpdate => _availableUpdate;
  bool get hasAvailableUpdate => _availableUpdate != null;
  bool get isDialogDismissedByUser => _userDismissedDialog;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _setState(OtaUiState next) {
    if (_disposed) return;
    _state = next;
    _safeNotify();
  }

  void _ensureListening() {
    if (_eventSub != null) return;
    try {
      _eventSub = _bridge.events.listen(_handleEvent, onError: (_) {});
    } on MissingPluginException {
      // Headless unit test environment
    }
  }

  void _handleEvent(Map<dynamic, dynamic> event) {
    final type = event['type']?.toString();
    final info = _activeDownloadInfo ?? _availableUpdate;
    if (info == null && type != 'error') return;

    switch (type) {
      case 'progress':
        _setState(
          OtaDownloading(
            info: info!,
            progress: (event['progress'] as num?)?.toDouble() ?? 0.0,
            percent: (event['percent'] as num?)?.toInt() ?? 0,
            downloadedMb: (event['downloadedMb'] as num?)?.toDouble() ?? 0.0,
            totalMb: (event['totalMb'] as num?)?.toDouble() ?? 0.0,
            mirror: event['mirror']?.toString() ?? 'Mirror',
          ),
        );
        break;
      case 'needs_permission':
        _setState(OtaNeedsInstallPermission(info!));
        break;
      case 'ready_to_install':
        _setState(OtaReadyRestartOrInstall(info!));
        break;
      case 'error':
        _setState(
          OtaError(
            event['message']?.toString() ?? 'Update download failed.',
            lastInfo: info,
          ),
        );
        break;
    }
  }

  /// Non-blocking startup initialization: checks `JustUpdated` once, then runs
  /// a silent background check across uncached mirrors without delaying UI.
  Future<void> initializeAndSilentCheck() async {
    if (_initialized) return;
    _initialized = true;
    _ensureListening();

    final justUpdated = await _bridge.consumeJustUpdated();
    if (justUpdated != null) {
      _setState(
        OtaJustUpdated(
          versionCode: (justUpdated['versionCode'] as num?)?.toInt() ?? 1,
          versionName: justUpdated['versionName']?.toString() ?? '1.0.0',
        ),
      );
      return;
    }

    await checkForUpdate(silent: true);
  }

  Future<void> checkForUpdate({bool silent = false}) async {
    _ensureListening();
    if (!silent) {
      _userDismissedDialog = false;
      _setState(const OtaChecking());
    }
    try {
      final info = await _bridge.checkForUpdate(
        githubRepo: githubRepo,
        liveSiteBaseUrl: liveSiteBaseUrl,
      );
      if (_disposed) return;
      if (info.hasUpdate) {
        _availableUpdate = info;
        if (!silent && !_userDismissedDialog) {
          _setState(OtaUpdateAvailable(info));
        } else {
          // Notify badge dot cleanly without popping modal uninvited
          _safeNotify();
        }
      } else {
        _availableUpdate = null;
        if (!silent && !_userDismissedDialog) {
          _setState(OtaUpToDate(info));
        } else {
          _safeNotify();
        }
      }
    } on MissingPluginException {
      if (!silent && !_userDismissedDialog) {
        _setState(const OtaError('OTA checks are supported on Android devices.'));
      }
    } catch (e) {
      if (!silent && !_userDismissedDialog) {
        _setState(
          OtaError(
            e.toString().replaceFirst('PlatformException(OTA_CHECK_FAILED, ', '').replaceAll(', null, null)', ''),
            lastInfo: _availableUpdate,
          ),
        );
      }
    }
  }

  Future<void> openFromToolbar() async {
    _userDismissedDialog = false;
    if (_availableUpdate != null && _state is OtaHidden) {
      _setState(OtaUpdateAvailable(_availableUpdate!));
      return;
    }
    await checkForUpdate(silent: false);
  }

  Future<void> startDownload(OtaVersionInfo info) async {
    _ensureListening();
    _userDismissedDialog = false;
    _activeDownloadInfo = info;
    _setState(
      OtaDownloading(
        info: info,
        progress: 0.0,
        percent: 0,
        downloadedMb: 0.0,
        totalMb: 0.0,
        mirror: 'Connecting...',
      ),
    );
    try {
      await _bridge.downloadAndInstall(
        info,
        githubRepo: githubRepo,
        liveSiteBaseUrl: liveSiteBaseUrl,
      );
    } catch (e) {
      _setState(
        OtaError('Could not start download: $e', lastInfo: info),
      );
    }
  }

  Future<void> openInstallPermissionSettings() async {
    try {
      await _bridge.openInstallPermissionSettings();
    } catch (_) {}
  }

  Future<void> retryInstallPending() async {
    try {
      await _bridge.retryInstallPending();
    } catch (_) {}
  }

  void dismiss() {
    _userDismissedDialog = true;
    _setState(const OtaHidden());
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSub?.cancel();
    super.dispose();
  }
}
