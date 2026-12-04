# frozen_string_literal: true

# Applies a revision to a disposable target only when the release gate is open.
# A denied decision does not call the target. Rollback stays available so a
# locked gate can still return the workload to the previous revision.
class ReleaseDeployer
  class Denied < StandardError
    attr_reader :revision

    def initialize(revision)
      @revision = revision
      super("release gate denied deployment of #{revision}")
    end
  end

  def initialize(shard:, target:, actor: "release-deployer")
    @shard = shard
    @target = target
    @actor = actor
  end

  def apply!(revision)
    revision = revision.to_s
    raise ArgumentError, "revision is required" if revision.empty?

    unless ReleaseGate.open?(@shard)
      AuditLog.record!(
        shard: @shard,
        actor: @actor,
        action: "deployment_denied",
        justification: "Release gate denied deployment of #{revision}",
        metadata: { revision: revision, gate: "locked" }
      )
      raise Denied, revision
    end

    previous = @target.current_revision
    intent = AuditLog.record!(
      shard: @shard,
      actor: @actor,
      action: "deployment_requested",
      justification: "Requested deployment of #{revision}",
      metadata: { revision: revision, previous_revision: previous }
    )
    @target.apply!(revision)
    begin
      AuditLog.record!(
        shard: @shard,
        actor: @actor,
        action: "deployment_applied",
        justification: "Deployed #{revision}",
        metadata: { revision: revision, previous_revision: previous, intent_id: intent.id }
      )
    rescue AuditLog::PersistenceError
      compensate!(previous)
      raise
    end
    { revision: revision, previous_revision: previous }
  end

  def rollback!
    # Emergency recovery must remain possible when audit storage is unavailable.
    # If recording its outcome fails, the error cannot undo the Docker operation.
    restored = @target.rollback!
    AuditLog.record!(
      shard: @shard,
      actor: @actor,
      action: "deployment_rolled_back",
      justification: "Rolled back to #{restored}",
      metadata: { revision: restored }
    )
    restored
  end

  private

  def compensate!(previous)
    if previous.nil?
      @target.remove!
    else
      @target.rollback!
    end
  rescue StandardError => e
    Rails.logger.error("[ReleaseDeployer] compensation after audit failure failed: #{e.class}")
  end
end
