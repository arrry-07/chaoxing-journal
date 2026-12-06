enum CheckpointRecoverySource { primary, history, unverifiedActive }

enum CheckpointRecoveryState { verified, partial, unavailable, unverified }

typedef CheckpointRecoveryCopy = ({
  CheckpointRecoverySource source,
  CheckpointRecoveryState state,
  int slot,
  String? fingerprint,
  Map<String, Object?>? data,
});

typedef CheckpointRecoveryCopies = ({
  String fingerprint,
  List<CheckpointRecoveryCopy> copies,
});
