// 职责: 自动升级数据模型 — 检查结果、版本信息、下载状态、进度及语义化/Fork 构建版本比较。
// 关联文件:
//   lib/shared/services/update/update_service.dart
//   lib/shared/services/update/update_source.dart
//   lib/shared/services/update/sources/github_releases_source.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/state-management.md

import 'package:pub_semver/pub_semver.dart';

final RegExp _forkCommitSuffix = RegExp(r'^g[0-9a-fA-F]{6,}$');

/// 版本比较：支持标准三段式版本号、SemVer 预发布标签以及形如 `0.10.8-g<sha>` 的 Fork 提交构建版本（忽略 `+build` 元数据）。
bool isNewerVersion(String latest, String current) {
  final parsedLatest = _parseComparableVersion(latest);
  final parsedCurrent = _parseComparableVersion(current);

  final maxSegments = parsedLatest.core.length > parsedCurrent.core.length
      ? parsedLatest.core.length
      : parsedCurrent.core.length;
  for (var i = 0; i < maxSegments; i++) {
    final l = i < parsedLatest.core.length ? parsedLatest.core[i] : 0;
    final c = i < parsedCurrent.core.length ? parsedCurrent.core[i] : 0;
    if (l != c) {
      return l > c;
    }
  }

  final latestSuffix = parsedLatest.suffix;
  final currentSuffix = parsedCurrent.suffix;
  if (latestSuffix == null && currentSuffix == null) {
    return false;
  }

  final latestIsFork =
      latestSuffix != null && _forkCommitSuffix.hasMatch(latestSuffix);
  final currentIsFork =
      currentSuffix != null && _forkCommitSuffix.hasMatch(currentSuffix);
  if (latestIsFork || currentIsFork) {
    // `X.Y.Z-g<sha>` 表示基于基线 `X.Y.Z` 之后的提交构建：
    // 1) 基线客户端收到同基线的 fork 构建视为有更新；
    // 2) 不同 sha 的最新 Release 视为新构建；相同 sha 则已是最新；
    // 3) 已在 fork 构建上时，裸基线 `X.Y.Z` 不视为更新。
    if (latestIsFork && currentSuffix == null) {
      return true;
    }
    if (latestIsFork && currentIsFork) {
      return latestSuffix.toLowerCase() != currentSuffix.toLowerCase();
    }
    if (latestSuffix == null && currentIsFork) {
      return false;
    }
    // 预发布版（如 `0.10.8-rc.1`）升级到 `0.10.8-g<sha>` 视为更新，反之不降级。
    return latestIsFork;
  }

  try {
    final semverLatest = Version.parse(parsedLatest.normalized);
    final semverCurrent = Version.parse(parsedCurrent.normalized);
    return semverLatest > semverCurrent;
  } on FormatException {
    return parsedLatest.normalized != parsedCurrent.normalized &&
        currentSuffix != null &&
        latestSuffix == null;
  }
}

({List<int> core, String? suffix, String normalized}) _parseComparableVersion(
  String raw,
) {
  var cleaned = raw.trim();
  if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
    cleaned = cleaned.substring(1);
  }
  cleaned = cleaned.split('+').first.trim();
  final dashIndex = cleaned.indexOf('-');
  final coreText = dashIndex >= 0 ? cleaned.substring(0, dashIndex) : cleaned;
  final suffixText = dashIndex >= 0
      ? cleaned.substring(dashIndex + 1).trim()
      : null;
  final suffix = (suffixText != null && suffixText.isNotEmpty)
      ? suffixText
      : null;
  final core = coreText
      .split('.')
      .map((part) => int.tryParse(part) ?? 0)
      .toList(growable: false);
  return (core: core, suffix: suffix, normalized: cleaned);
}

/// 检查结果
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

final class UpdateAvailable extends UpdateCheckResult {
  final UpdateInfo info;
  const UpdateAvailable(this.info);
}

final class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate();
}

final class UpdateCheckFailed extends UpdateCheckResult {
  final String error;
  const UpdateCheckFailed(this.error);
}

/// 单个版本更新信息
class UpdateInfo {
  final String version;
  final String downloadUrl;
  final String? fallbackDownloadUrl;
  final int? fileSize;
  final String? releaseNotes;

  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    this.fallbackDownloadUrl,
    this.fileSize,
    this.releaseNotes,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    return UpdateInfo(
      version: json['version'] as String,
      downloadUrl: json['download_url'] as String,
      fileSize: json['file_size'] as int?,
      releaseNotes: json['release_notes'] as String?,
    );
  }
}

/// 更新状态
enum UpdateDownloadState { idle, downloading, downloaded, applying }

/// 下载进度
class UpdateProgress {
  final UpdateDownloadState state;
  final double? progress;
  final String? error;

  const UpdateProgress({required this.state, this.progress, this.error});

  const UpdateProgress.idle() : this(state: UpdateDownloadState.idle);

  const UpdateProgress.downloading(double progress)
    : this(state: UpdateDownloadState.downloading, progress: progress);

  const UpdateProgress.downloaded()
    : this(state: UpdateDownloadState.downloaded);

  const UpdateProgress.applying() : this(state: UpdateDownloadState.applying);

  const UpdateProgress.error(String error)
    : this(state: UpdateDownloadState.idle, error: error);
}
