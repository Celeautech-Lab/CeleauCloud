/// What a file system is for, when the NAS tells it (see `classifyDisks`).
enum DiskRole { pool, data, parity, system, other }

/// Usage of one mounted file system (from `df -P`).
class DiskUsage {
  const DiskUsage({
    required this.device,
    required this.mountPoint,
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
    this.role = DiskRole.other,
    this.name,
  });

  /// Pool, data, parity or system disk; [name] is the one SnapRAID gives it
  /// (`d1`, `parity`...).
  final DiskRole role;
  final String? name;

  DiskUsage withRole(DiskRole role, {String? name}) => DiskUsage(
    device: device,
    mountPoint: mountPoint,
    totalBytes: totalBytes,
    usedBytes: usedBytes,
    availableBytes: availableBytes,
    role: role,
    name: name,
  );

  final String device;
  final String mountPoint;
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;

  /// Same formula as `df`: used / (used + available).
  double get usedFraction {
    final denominator = usedBytes + availableBytes;
    if (denominator <= 0) return 0;
    return (usedBytes / denominator).clamp(0.0, 1.0);
  }
}

/// Snapshot of a node's health.
class SystemStats {
  const SystemStats({
    required this.fetchedAt,
    this.hostname,
    this.osName,
    this.uptime,
    this.loadAverage,
    this.cpuCores,
    this.cpuUsagePercent,
    this.memTotalBytes,
    this.memAvailableBytes,
    this.swapTotalBytes,
    this.swapFreeBytes,
    this.cpuTemperatureC,
    this.disks = const [],
  });

  final DateTime fetchedAt;
  final String? hostname;
  final String? osName;
  final Duration? uptime;

  /// 1, 5 and 15 minutes.
  final List<double>? loadAverage;
  final int? cpuCores;
  final double? cpuUsagePercent;
  final int? memTotalBytes;
  final int? memAvailableBytes;
  final int? swapTotalBytes;
  final int? swapFreeBytes;
  final double? cpuTemperatureC;
  final List<DiskUsage> disks;

  int? get memUsedBytes => (memTotalBytes != null && memAvailableBytes != null)
      ? memTotalBytes! - memAvailableBytes!
      : null;

  double? get memUsedFraction {
    final used = memUsedBytes;
    if (used == null || memTotalBytes == null || memTotalBytes == 0) {
      return null;
    }
    return (used / memTotalBytes!).clamp(0.0, 1.0);
  }

  int? get swapUsedBytes => (swapTotalBytes != null && swapFreeBytes != null)
      ? swapTotalBytes! - swapFreeBytes!
      : null;

  /// The root file system, or the first disk.
  DiskUsage? get rootDisk {
    for (final d in disks) {
      if (d.mountPoint == '/') return d;
    }
    return disks.isEmpty ? null : disks.first;
  }
}
