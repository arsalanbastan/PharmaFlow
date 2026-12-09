enum SyncStatus { pending, processing, synced, failed, paused }

extension SyncStatusX on SyncStatus {
  String get dbValue => switch (this) {
    SyncStatus.pending => 'PENDING',
    SyncStatus.processing => 'PROCESSING',
    SyncStatus.synced => 'SYNCED',
    SyncStatus.failed => 'FAILED',
    SyncStatus.paused => 'PAUSED',
  };

  static SyncStatus fromDbValue(String value) {
    switch (value.trim().toUpperCase()) {
      case 'PENDING':
        return SyncStatus.pending;
      case 'PROCESSING':
        return SyncStatus.processing;
      case 'SYNCED':
        return SyncStatus.synced;
      case 'PAUSED':
        return SyncStatus.paused;
      case 'FAILED':
        return SyncStatus.failed;
    }

    throw ArgumentError.value(value, 'value', 'Invalid sync status');
  }
}
