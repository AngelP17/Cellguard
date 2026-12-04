# frozen_string_literal: true

# Shared release decision used by the public gate endpoint and the deployer.
class ReleaseGate
  def self.budget_for!(shard)
    shard.association(:error_budget).reset
    budget = shard.error_budget
    return budget if budget && !budget.stale?

    BudgetEvaluator.new.evaluate!(shard: shard)
  end

  def self.open?(shard)
    budget_for!(shard).release_gate_open?
  end
end
