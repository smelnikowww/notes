enum SyncRelation { upToDate, remoteAhead, localAhead, diverged }

class SyncSnapshot {
  const SyncSnapshot({
    required this.branch,
    required this.localHead,
    required this.remoteHead,
    required this.relation,
    required this.workingTreeDirty,
    required this.localStateChanges,
  });

  final String branch;
  final String? localHead;
  final String? remoteHead;
  final SyncRelation relation;
  final bool workingTreeDirty;
  final bool localStateChanges;

  bool get hasLocalChanges => workingTreeDirty || localStateChanges;

  /// Remote is ahead and there is nothing local to lose: safe to pull.
  bool get canPullCleanly =>
      relation == SyncRelation.remoteAhead && !hasLocalChanges;

  /// Local has commits not in remote and remote did not move: fast-forward push.
  bool get canPushFastForward =>
      relation == SyncRelation.localAhead && !workingTreeDirty;

  /// Histories diverged or remote moved while local has changes.
  bool get needsConflict =>
      relation == SyncRelation.diverged ||
      (relation == SyncRelation.remoteAhead && hasLocalChanges);

  bool get isUpToDate => relation == SyncRelation.upToDate;
}

class GitCommit {
  const GitCommit({
    required this.sha,
    required this.shortSha,
    required this.author,
    required this.date,
    required this.subject,
  });

  final String sha;
  final String shortSha;
  final String author;
  final DateTime date;
  final String subject;
}
