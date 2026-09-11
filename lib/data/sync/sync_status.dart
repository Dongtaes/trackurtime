enum SyncState { idle, syncing, error }

/// What the settings screen shows. A sync engine that cannot be seen
/// cannot be trusted, so every field here is rendered somewhere.
class SyncStatus {
  const SyncStatus({
    required this.state,
    this.lastSuccess,
    this.pendingRows = 0,
    this.message,
  });

  final SyncState state;
  final DateTime? lastSuccess;
  final int pendingRows;
  final String? message;

  SyncStatus copyWith({
    SyncState? state,
    DateTime? lastSuccess,
    int? pendingRows,
    String? message,
  }) =>
      SyncStatus(
        state: state ?? this.state,
        lastSuccess: lastSuccess ?? this.lastSuccess,
        pendingRows: pendingRows ?? this.pendingRows,
        message: message,
      );
}
