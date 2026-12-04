class Shard < ApplicationRecord
  has_one :error_budget, dependent: :destroy
  has_many :job_stats, dependent: :destroy
  has_many :incidents, dependent: :destroy
  has_many :audit_logs, dependent: :destroy
  has_many :agent_executions, dependent: :nullify

  validates :name, presence: true, uniqueness: true

  # Shard row, then the error-budget row. Audit writes take their chain lock
  # only after this, so evaluation and agent runs cannot deadlock.
  def lock_budget_state!
    return unless self.class.connection.adapter_name.match?(/postgres/i)

    lock!
    error_budget.lock! if error_budget&.persisted?
  end
end
