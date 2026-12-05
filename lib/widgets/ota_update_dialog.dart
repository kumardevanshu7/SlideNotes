import 'package:flutter/material.dart';
import '../services/ota_update_service.dart';
import '../theme/app_theme.dart';
import 'skeleton_loaders.dart';

/// Renders the interactive OTA modal dialog for every sealed [OtaUiState].
class OtaUpdateDialog extends StatelessWidget {
  final OtaUpdateController controller;

  const OtaUpdateDialog({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final state = controller.state;
        if (state is OtaHidden) {
          return const SizedBox.shrink();
        }

        return AlertDialog(
          backgroundColor: canvasBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          contentPadding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380, maxHeight: 460),
            child: _buildBody(
              context: context,
              state: state,
              softBg: softBg,
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
              borderSubtle: borderSubtle,
            ),
          ),
          actions: _buildActions(context, state, canvasBg, inkPrimary, inkSecondary),
        );
      },
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required OtaUiState state,
    required Color softBg,
    required Color inkPrimary,
    required Color inkSecondary,
    required Color borderSubtle,
  }) {
    switch (state) {
      case OtaHidden():
        return const SizedBox.shrink();

      case OtaChecking(:final message):
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 4),
            const SlideNotesLogoMark(size: 44),
            const SizedBox(height: 12),
            Text(
              'Checking for Updates',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: inkSecondary),
            ),
            const SizedBox(height: 16),
            const CardListSkeleton(rows: 2),
          ],
        );

      case OtaUpToDate(:final info):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.impGreen.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.check_circle_outline_rounded,
                    color: AppColors.impGreen,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Slide Notes is Up to Date',
                    style: TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Installed: v${info.currentVersionName} (Build ${info.currentVersionCode})',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Server: v${info.versionName} (Build ${info.versionCode}) • ${info.mirrorSource}',
                    style: TextStyle(fontSize: 12.5, color: inkSecondary),
                  ),
                  if (info.updatedAt.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Updated: ${info.updatedAt}',
                      style: TextStyle(fontSize: 11.5, color: inkSecondary),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );

      case OtaUpdateAvailable(:final info):
        final latest = info.releases.isNotEmpty ? info.releases.first : null;
        final missedOlder =
            info.releases.length > 1 ? info.releases.sublist(1) : const <OtaReleaseEntry>[];

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.vaultIndigo.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.system_update_rounded,
                    color: AppColors.vaultIndigo,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Update Available · v${info.versionName}',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: inkPrimary,
                        ),
                      ),
                      Text(
                        'Build ${info.currentVersionCode} → ${info.versionCode} (${info.mirrorSource})',
                        style: TextStyle(fontSize: 11.5, color: inkSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (latest != null)
                      _ReleaseCard(
                        badge: 'LATEST',
                        badgeColor: AppColors.impGreen,
                        entry: latest,
                        softBg: softBg,
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                        borderSubtle: borderSubtle,
                      ),
                    if (missedOlder.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'PREVIOUS MISSED UPDATES',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final older in missedOlder) ...[
                        _ReleaseCard(
                          badge: 'v${older.versionName}',
                          badgeColor: AppColors.vaultIndigo,
                          entry: older,
                          softBg: softBg,
                          inkPrimary: inkPrimary,
                          inkSecondary: inkSecondary,
                          borderSubtle: borderSubtle,
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        );

      case OtaDownloading(
          :final info,
          :final progress,
          :final percent,
          :final downloadedMb,
          :final totalMb,
          :final mirror
        ):
        final mbText = totalMb > 0
            ? '${downloadedMb.toStringAsFixed(1)} MB / ${totalMb.toStringAsFixed(1)} MB'
            : '${downloadedMb.toStringAsFixed(1)} MB downloaded';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Downloading v${info.versionName}...',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Source: $mirror',
              style: TextStyle(fontSize: 12, color: inkSecondary),
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: totalMb > 0 ? progress : null,
                minHeight: 8,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '$percent%',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  mbText,
                  style: TextStyle(fontSize: 12.5, color: inkSecondary),
                ),
              ],
            ),
          ],
        );

      case OtaNeedsInstallPermission(:final info):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.admin_panel_settings_outlined,
              size: 36,
              color: AppColors.vaultIndigo,
            ),
            const SizedBox(height: 12),
            Text(
              'Allow App Installs',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Slide Notes v${info.versionName} is downloaded and verified. Enable "Allow from this source" in Android Settings — installation will resume automatically when you return.',
              style: TextStyle(fontSize: 13, height: 1.4, color: inkSecondary),
            ),
          ],
        );

      case OtaReadyRestartOrInstall(:final info):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.install_mobile_rounded,
              size: 36,
              color: AppColors.impGreen,
            ),
            const SizedBox(height: 12),
            Text(
              'Ready to Install v${info.versionName}',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'The Android installer has been launched. If it did not open, tap Install Now below.',
              style: TextStyle(fontSize: 13, height: 1.4, color: inkSecondary),
            ),
          ],
        );

      case OtaJustUpdated(:final versionCode, :final versionName):
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: AppColors.impGreen.withOpacity(0.16),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.celebration_rounded,
                size: 28,
                color: AppColors.impGreen,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Updated to v$versionName!',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Slide Notes is now running Build $versionCode. All your notes, collections, and encrypted Vault data were preserved.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.4, color: inkSecondary),
            ),
          ],
        );

      case OtaError(:final message):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 34,
              color: AppColors.unimpCoral,
            ),
            const SizedBox(height: 10),
            Text(
              'Update Check Failed',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: TextStyle(fontSize: 13, height: 1.4, color: inkSecondary),
            ),
          ],
        );
    }
  }

  List<Widget> _buildActions(
    BuildContext context,
    OtaUiState state,
    Color canvasBg,
    Color inkPrimary,
    Color inkSecondary,
  ) {
    switch (state) {
      case OtaHidden():
      case OtaChecking():
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Cancel', style: TextStyle(color: inkSecondary)),
          ),
        ];

      case OtaUpToDate():
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Close', style: TextStyle(color: inkSecondary)),
          ),
          FilledButton(
            key: const Key('ota_fetch_live_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
            ),
            onPressed: () => controller.checkForUpdate(silent: false),
            child: const Text('Fetch Live'),
          ),
        ];

      case OtaUpdateAvailable(:final info):
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Later', style: TextStyle(color: inkSecondary)),
          ),
          TextButton(
            key: const Key('ota_refetch_btn'),
            onPressed: () => controller.checkForUpdate(silent: false),
            child: const Text('Re-fetch'),
          ),
          FilledButton(
            key: const Key('ota_download_install_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.impGreen,
              foregroundColor: Colors.white,
            ),
            onPressed: () => controller.startDownload(info),
            child: const Text('Download & Install'),
          ),
        ];

      case OtaDownloading():
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Hide', style: TextStyle(color: inkSecondary)),
          ),
        ];

      case OtaNeedsInstallPermission():
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Cancel', style: TextStyle(color: inkSecondary)),
          ),
          FilledButton(
            key: const Key('ota_open_settings_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.vaultIndigo,
              foregroundColor: Colors.white,
            ),
            onPressed: controller.openInstallPermissionSettings,
            child: const Text('Open Settings'),
          ),
        ];

      case OtaReadyRestartOrInstall():
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Close', style: TextStyle(color: inkSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.impGreen,
              foregroundColor: Colors.white,
            ),
            onPressed: controller.retryInstallPending,
            child: const Text('Install Now'),
          ),
        ];

      case OtaJustUpdated():
        return [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
            ),
            onPressed: controller.dismiss,
            child: const Text('Awesome!'),
          ),
        ];

      case OtaError(:final lastInfo):
        return [
          TextButton(
            onPressed: controller.dismiss,
            child: Text('Close', style: TextStyle(color: inkSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
            ),
            onPressed: () {
              if (lastInfo != null && lastInfo.hasUpdate) {
                controller.startDownload(lastInfo);
              } else {
                controller.checkForUpdate(silent: false);
              }
            },
            child: const Text('Retry'),
          ),
        ];
    }
  }
}

class _ReleaseCard extends StatelessWidget {
  final String badge;
  final Color badgeColor;
  final OtaReleaseEntry entry;
  final Color softBg;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color borderSubtle;

  const _ReleaseCard({
    required this.badge,
    required this.badgeColor,
    required this.entry,
    required this.softBg,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.borderSubtle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: softBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'v${entry.versionName} (${entry.versionCode})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (entry.points.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final pt in entry.points)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• ',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: badgeColor,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        pt,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.3,
                          color: inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
