# frozen_string_literal: true

require "test_helper"

class AgentWorkerTest < ActiveSupport::TestCase
  NAMES = %w[budget_guard chaos_orchestrator incident_response healing].freeze

  setup do
    @previous = NAMES.index_with { |name| AgentConfig.enabled?(name) }
    @previous_global = AgentConfig.global_enabled?
    AgentConfig.set!("agents_enabled", "true")
    NAMES.each { |name| AgentConfig.toggle!(name, true) }
    @shard = Shard.create!(name: "workers-#{SecureRandom.hex(4)}")
    @shard.create_error_budget!(
      slo_target: 0.999,
      window_days: 30,
      window_start: 1.day.ago,
      budget_consumed: 0.01,
      budget_remaining: 0.9,
      current_burn_rate: 0.1,
      release_gate_open: true,
      evaluated_at: Time.current
    )
  end

  teardown do
    AgentConfig.set!("agents_enabled", @previous_global.to_s)
    @previous.each { |name, enabled| AgentConfig.toggle!(name, enabled) }
  end

  test "the scheduler worker runs all four agents to completion" do
    jobs = []
    AgentRunJob.stub(:perform_async, ->(name, target) { jobs << [name, target] }) do
      AgentSchedulerJob.new.perform
    end

    dispatched = jobs.select { |_name, target| target == @shard.name }.map(&:first)
    assert_equal NAMES.sort, dispatched.sort

    dispatched.each do |name|
      AgentRunJob.new.perform(name, @shard.name)
    end

    rows = AgentExecution.where(shard: @shard).order(:id)
    assert_equal NAMES.sort, rows.map(&:agent_name).sort
    assert rows.all?(&:completed?), rows.map { |row| [row.agent_name, row.status, row.error_message] }.inspect
    assert AuditLog.chain_intact?(@shard)
  end
end
