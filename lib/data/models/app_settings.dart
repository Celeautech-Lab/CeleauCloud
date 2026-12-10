enum AppThemeMode { system, light, dark }

/// Default commands. They are generic Debian / OpenMediaVault commands and can
/// all be changed in Settings.
abstract final class DefaultCommands {
  static const update =
      'export DEBIAN_FRONTEND=noninteractive; apt update && apt upgrade -y';
  static const expressSync = 'snapraid sync';
}

/// Non-sensitive preferences, persisted as JSON in shared_preferences.
class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.dark,
    this.onboardingDone = false,
    this.autoRefreshSeconds = 30,
    this.loggingEnabled = true,
    this.logRetentionDays = 30,
    this.logMaxEntries = 2000,
    this.relockOnBackground = false,
    this.syncScriptPath = '',
    this.syncLogPath = '',
    this.piScriptsUseSudo = false,
    this.cronUseRootCrontab = false,
    this.expressSyncCommand = DefaultCommands.expressSync,
    this.expressSyncUseSudo = true,
    this.updateCommand = DefaultCommands.update,
    this.syncLogLines = 500,
    this.cloudStartPath = '',
    this.cloudGridView = true,
    this.showHiddenFiles = false,
    this.cloudSort = 'name',
    this.cloudSortAscending = true,
    this.downloadDirectory = '',
    this.askDownloadLocation = true,
    this.usbTransferUseSudo = false,
    this.cloudRootOnNas = '',
    this.usbPopup = true,
    this.snapraidConfigPath = '',
    this.syncMaxAgeHours = 48,
    this.scrubMaxAgeDays = 30,
    this.lastScrubAt = '',
    this.lastUsbBackupAt = '',
    this.usbBackupMaxAgeDays = 30,
    this.versionsMaxCount = 5,
    this.versionsKeepDays = 30,
  });

  final AppThemeMode themeMode;
  final bool onboardingDone;

  /// Dashboard auto refresh period, 0 = off.
  final int autoRefreshSeconds;

  // Activity logs.
  final bool loggingEnabled;

  /// Entries older than this are removed, 0 = keep forever.
  final int logRetentionDays;
  final int logMaxEntries;

  // App lock.
  final bool relockOnBackground;

  // SnapRAID sync script of the Raspberry Pi.
  final String syncScriptPath;
  final String syncLogPath;
  final bool piScriptsUseSudo;
  final bool cronUseRootCrontab;

  // NAS commands.
  final String expressSyncCommand;
  final bool expressSyncUseSudo;

  /// Used for both nodes, always run as root.
  final String updateCommand;
  final int syncLogLines;

  // Cloud (FileBrowser).
  /// Folder opened first in the Cloud tab, inside the FileBrowser user's
  /// scope. Empty = its root.
  final String cloudStartPath;

  /// Grid (thumbnails) or list layout in the Cloud tab.
  final bool cloudGridView;
  final bool showHiddenFiles;

  /// A `CloudSort` name.
  final String cloudSort;
  final bool cloudSortAscending;

  /// Desktop only. Empty = the system Downloads folder.
  final String downloadDirectory;
  final bool askDownloadLocation;

  /// Comma separated folders where USB drives get mounted on the NAS.
  final bool usbTransferUseSudo;

  /// The folder of the NAS that FileBrowser serves (USB transfers).
  final String cloudRootOnNas;

  /// Open a window when a USB drive is plugged into the NAS.
  final bool usbPopup;

  /// SnapRAID configuration file of the NAS. Empty = detected.
  final String snapraidConfigPath;

  /// Health alert when the last successful sync is older than this.
  final int syncMaxAgeHours;

  /// Health alert when nothing has been scrubbed for this many days.
  final int scrubMaxAgeDays;

  /// End of the last "Scrub now" that succeeded here (ISO 8601, UTC), kept
  /// on this device. The night scrubs are read from the Pi's journal.
  final String lastScrubAt;

  /// Instant of the last complete USB backup; empty when none.
  final String lastUsbBackupAt;

  /// Days after which a USB backup is called stale; 0 turns the alert off.
  final int usbBackupMaxAgeDays;

  /// File versions kept per file, and for how many days.
  final int versionsMaxCount;
  final int versionsKeepDays;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    bool? onboardingDone,
    int? autoRefreshSeconds,
    bool? loggingEnabled,
    int? logRetentionDays,
    int? logMaxEntries,
    bool? relockOnBackground,
    String? syncScriptPath,
    String? syncLogPath,
    bool? piScriptsUseSudo,
    bool? cronUseRootCrontab,
    String? expressSyncCommand,
    bool? expressSyncUseSudo,
    String? updateCommand,
    int? syncLogLines,
    String? cloudStartPath,
    bool? cloudGridView,
    bool? showHiddenFiles,
    String? cloudSort,
    bool? cloudSortAscending,
    String? downloadDirectory,
    bool? askDownloadLocation,
    bool? usbTransferUseSudo,
    String? cloudRootOnNas,
    bool? usbPopup,
    String? snapraidConfigPath,
    int? syncMaxAgeHours,
    int? scrubMaxAgeDays,
    String? lastScrubAt,
    String? lastUsbBackupAt,
    int? usbBackupMaxAgeDays,
    int? versionsMaxCount,
    int? versionsKeepDays,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    onboardingDone: onboardingDone ?? this.onboardingDone,
    autoRefreshSeconds: autoRefreshSeconds ?? this.autoRefreshSeconds,
    loggingEnabled: loggingEnabled ?? this.loggingEnabled,
    logRetentionDays: logRetentionDays ?? this.logRetentionDays,
    logMaxEntries: logMaxEntries ?? this.logMaxEntries,
    relockOnBackground: relockOnBackground ?? this.relockOnBackground,
    syncScriptPath: syncScriptPath ?? this.syncScriptPath,
    syncLogPath: syncLogPath ?? this.syncLogPath,
    piScriptsUseSudo: piScriptsUseSudo ?? this.piScriptsUseSudo,
    cronUseRootCrontab: cronUseRootCrontab ?? this.cronUseRootCrontab,
    expressSyncCommand: expressSyncCommand ?? this.expressSyncCommand,
    expressSyncUseSudo: expressSyncUseSudo ?? this.expressSyncUseSudo,
    updateCommand: updateCommand ?? this.updateCommand,
    syncLogLines: syncLogLines ?? this.syncLogLines,
    cloudStartPath: cloudStartPath ?? this.cloudStartPath,
    cloudGridView: cloudGridView ?? this.cloudGridView,
    showHiddenFiles: showHiddenFiles ?? this.showHiddenFiles,
    cloudSort: cloudSort ?? this.cloudSort,
    cloudSortAscending: cloudSortAscending ?? this.cloudSortAscending,
    downloadDirectory: downloadDirectory ?? this.downloadDirectory,
    askDownloadLocation: askDownloadLocation ?? this.askDownloadLocation,
    usbTransferUseSudo: usbTransferUseSudo ?? this.usbTransferUseSudo,
    cloudRootOnNas: cloudRootOnNas ?? this.cloudRootOnNas,
    usbPopup: usbPopup ?? this.usbPopup,
    snapraidConfigPath: snapraidConfigPath ?? this.snapraidConfigPath,
    syncMaxAgeHours: syncMaxAgeHours ?? this.syncMaxAgeHours,
    scrubMaxAgeDays: scrubMaxAgeDays ?? this.scrubMaxAgeDays,
    lastScrubAt: lastScrubAt ?? this.lastScrubAt,
    lastUsbBackupAt: lastUsbBackupAt ?? this.lastUsbBackupAt,
    usbBackupMaxAgeDays: usbBackupMaxAgeDays ?? this.usbBackupMaxAgeDays,
    versionsMaxCount: versionsMaxCount ?? this.versionsMaxCount,
    versionsKeepDays: versionsKeepDays ?? this.versionsKeepDays,
  );

  Map<String, Object?> toJson() => {
    'themeMode': themeMode.name,
    'onboardingDone': onboardingDone,
    'autoRefreshSeconds': autoRefreshSeconds,
    'loggingEnabled': loggingEnabled,
    'logRetentionDays': logRetentionDays,
    'logMaxEntries': logMaxEntries,
    'relockOnBackground': relockOnBackground,
    'syncScriptPath': syncScriptPath,
    'syncLogPath': syncLogPath,
    'piScriptsUseSudo': piScriptsUseSudo,
    'cronUseRootCrontab': cronUseRootCrontab,
    'expressSyncCommand': expressSyncCommand,
    'expressSyncUseSudo': expressSyncUseSudo,
    'updateCommand': updateCommand,
    'syncLogLines': syncLogLines,
    'cloudStartPath': cloudStartPath,
    'cloudGridView': cloudGridView,
    'showHiddenFiles': showHiddenFiles,
    'cloudSort': cloudSort,
    'cloudSortAscending': cloudSortAscending,
    'downloadDirectory': downloadDirectory,
    'askWhereToDownload': askDownloadLocation,
    'usbTransferUseSudo': usbTransferUseSudo,
    'cloudRootOnNas': cloudRootOnNas,
    'usbPopup': usbPopup,
    'snapraidConfigPath': snapraidConfigPath,
    'syncMaxAgeHours': syncMaxAgeHours,
    'scrubMaxAgeDays': scrubMaxAgeDays,
    'lastScrubAt': lastScrubAt,
    'lastUsbBackupAt': lastUsbBackupAt,
    'usbBackupMaxAgeDays': usbBackupMaxAgeDays,
    'versionsMaxCount': versionsMaxCount,
    'versionsKeepDays': versionsKeepDays,
  };

  factory AppSettings.fromJson(Map<String, Object?> j) {
    const d = AppSettings();
    T read<T>(String key, T fallback) {
      final v = j[key];
      if (v is T) return v;
      if (fallback is int && v is num) return v.toInt() as T;
      return fallback;
    }

    return AppSettings(
      themeMode: AppThemeMode.values.firstWhere(
        (m) => m.name == j['themeMode'],
        orElse: () => d.themeMode,
      ),
      onboardingDone: read('onboardingDone', d.onboardingDone),
      autoRefreshSeconds: read('autoRefreshSeconds', d.autoRefreshSeconds),
      loggingEnabled: read('loggingEnabled', d.loggingEnabled),
      logRetentionDays: read('logRetentionDays', d.logRetentionDays),
      logMaxEntries: read('logMaxEntries', d.logMaxEntries),
      relockOnBackground: read('relockOnBackground', d.relockOnBackground),
      syncScriptPath: read('syncScriptPath', d.syncScriptPath),
      syncLogPath: read('syncLogPath', d.syncLogPath),
      piScriptsUseSudo: read('piScriptsUseSudo', d.piScriptsUseSudo),
      cronUseRootCrontab: read('cronUseRootCrontab', d.cronUseRootCrontab),
      expressSyncCommand: read('expressSyncCommand', d.expressSyncCommand),
      expressSyncUseSudo: read('expressSyncUseSudo', d.expressSyncUseSudo),
      updateCommand: read('updateCommand', d.updateCommand),
      syncLogLines: read('syncLogLines', d.syncLogLines),
      cloudStartPath: read('cloudStartPath', d.cloudStartPath),
      cloudGridView: read('cloudGridView', d.cloudGridView),
      showHiddenFiles: read('showHiddenFiles', d.showHiddenFiles),
      cloudSort: read('cloudSort', d.cloudSort),
      cloudSortAscending: read('cloudSortAscending', d.cloudSortAscending),
      downloadDirectory: read('downloadDirectory', d.downloadDirectory),
      // New key: asking is the default since v3.
      askDownloadLocation: read('askWhereToDownload', d.askDownloadLocation),
      usbTransferUseSudo: read('usbTransferUseSudo', d.usbTransferUseSudo),
      // v1 "start folder" was an SSH path, now the USB destination.
      cloudRootOnNas: read('cloudRootOnNas', d.cloudRootOnNas),
      usbPopup: read('usbPopup', d.usbPopup),
      snapraidConfigPath: read('snapraidConfigPath', d.snapraidConfigPath),
      syncMaxAgeHours: read('syncMaxAgeHours', d.syncMaxAgeHours),
      scrubMaxAgeDays: read('scrubMaxAgeDays', d.scrubMaxAgeDays),
      lastScrubAt: read('lastScrubAt', d.lastScrubAt),
      lastUsbBackupAt: read('lastUsbBackupAt', d.lastUsbBackupAt),
      usbBackupMaxAgeDays: read('usbBackupMaxAgeDays', d.usbBackupMaxAgeDays),
      versionsMaxCount: read('versionsMaxCount', d.versionsMaxCount),
      versionsKeepDays: read('versionsKeepDays', d.versionsKeepDays),
    );
  }
}
