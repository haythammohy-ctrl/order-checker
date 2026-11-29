class OfflineQueuePermanentFailure implements Exception {
  const OfflineQueuePermanentFailure(this.reason);

  final String reason;
}

class OfflineQueueFailure {
  const OfflineQueueFailure({required this.txId, required this.reason});

  final String txId;
  final String reason;
}
