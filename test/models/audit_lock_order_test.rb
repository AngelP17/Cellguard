# frozen_string_literal: true

require "test_helper"
require "timeout"

class AuditLockOrderTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "a standalone gate refresh holds budget locks through the decision write" do
    shard = Shard.create!(name: "gate-lock-#{SecureRandom.hex(4)}")
    shard.create_error_budget!(
      slo_target: 0.999,
      window_days: 30,
      window_start: 1.day.ago,
      budget_consumed: 0,
      budget_remaining: 1,
      current_burn_rate: 0,
      release_gate_open: true,
      evaluated_at: 1.hour.ago
    )
    connection = Shard.connection
    refute connection.transaction_open?
    observed = []
    listener = lambda do |*args|
      sql = args.last.fetch(:sql)
      if sql.match?(/FOR UPDATE/i) && sql.match?(/"(shards|error_budgets)"/)
        observed << [sql.include?('"shards"') ? :shard_lock : :budget_lock, connection.transaction_open?]
      elsif sql.match?(/\AUPDATE "error_budgets"/i)
        observed << [:budget_write, connection.transaction_open?]
      end
    end

    ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      assert ReleaseGate.budget_for!(shard).release_gate_open?
    end

    assert_equal [[:shard_lock, true], [:budget_lock, true], [:budget_write, true]], observed
    refute connection.transaction_open?
  ensure
    shard&.destroy!
  end

  test "evaluation and an audited agent write do not deadlock" do
    shard = Shard.create!(name: "lock-order-#{SecureRandom.hex(4)}")
    shard.create_error_budget!(
      slo_target: 0.999,
      window_days: 30,
      window_start: 1.day.ago,
      budget_consumed: 0,
      budget_remaining: 1,
      current_burn_rate: 0,
      release_gate_open: true,
      evaluated_at: 1.hour.ago
    )
    errors = []
    error_lock = Mutex.new

    threads = [true, false].map do |audit_first|
      Thread.new do
        Rails.application.executor.wrap do
          ActiveRecord::Base.connection_pool.with_connection do
            target = Shard.find(shard.id)
            ActiveRecord::Base.transaction do
              if audit_first
                AuditLog.record!(shard: target, actor: "agent", action: "agent_run", justification: "run", metadata: {})
                sleep 0.2
                BudgetEvaluator.new.evaluate!(shard: Shard.find(shard.id))
              else
                BudgetEvaluator.new.evaluate!(shard: target)
                sleep 0.2
                AuditLog.record!(shard: Shard.find(shard.id), actor: "eval", action: "evaluation_run", justification: "eval", metadata: {})
              end
            end
          end
        end
      rescue StandardError => e
        error_lock.synchronize { errors << e }
      end
    end

    Timeout.timeout(8) { threads.each(&:join) }
    assert_empty errors, errors.map { |error| "#{error.class}: #{error.message}" }.join("\n")
  ensure
    if shard
      AuditLog.where(shard_id: shard.id).delete_all
      AgentExecution.where(shard_id: shard.id).delete_all
      Incident.where(shard_id: shard.id).delete_all
      JobStat.where(shard_id: shard.id).delete_all
      ErrorBudget.where(shard_id: shard.id).delete_all
      shard.delete
    end
  end
end
