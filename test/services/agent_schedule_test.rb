require "test_helper"
require "minitest/mock"

class AgentScheduleTest < ActiveSupport::TestCase
  test "the scheduled tick dispatches only enabled agents for each shard" do
    shard = Shard.create!(name: "scheduler-proof")
    AgentConfig.set!("agents_enabled", "true")
    names = %w[budget_guard healing incident_response chaos_orchestrator]
    jobs = []
    enqueue = ->(name, target) { jobs << [name, target]; "test-jid" }
    AgentRunJob.stub(:perform_async, enqueue) do
      names.each { |name| AgentConfig.toggle!(name, true) }
      AgentSchedulerJob.new.perform
      assert_equal names.sort, jobs.select { |_name, target| target == shard.name }.map(&:first).sort
      jobs.clear
      AgentConfig.toggle!("chaos_orchestrator", false)
      AgentSchedulerJob.new.perform
      assert_equal (names - ["chaos_orchestrator"]).sort,
        jobs.select { |_name, target| target == shard.name }.map(&:first).sort
    end
  end
end
