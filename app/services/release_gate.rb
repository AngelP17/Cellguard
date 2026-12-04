# frozen_string_literal: true

# Shared release decision used by the public gate endpoint and the deployer.
class ReleaseGate
  def self.budget_for!(shard)
    shard.association(:error_budget).reset
    budget = shard.error_budget || shard.create_error_budget!(
      slo_target: 0.999,
      window_days: 30,
      window_start: Time.current
    )
    if budget.stale?
      BudgetEvaluator.new.evaluate!(shard: shard)
      budget.reload
    end
    budget
  end

  def self.open?(shard)
    budget_for!(shard).release_gate_open?
  end
end
