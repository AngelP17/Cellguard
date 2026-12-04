# frozen_string_literal: true

require "test_helper"

class ReleaseDeployerTest < ActiveSupport::TestCase
  setup do
    @shard = Shard.create!(name: "deployer-#{SecureRandom.hex(4)}")
    @shard.create_error_budget!(
      slo_target: 0.999,
      window_days: 30,
      window_start: 1.day.ago,
      budget_consumed: 0,
      budget_remaining: 1,
      current_burn_rate: 0,
      release_gate_open: true,
      evaluated_at: Time.current
    )
    @target = MemoryTarget.new
    @deployer = ReleaseDeployer.new(shard: @shard, target: @target)
  end

  test "a locked gate does not touch the target" do
    @shard.error_budget.update!(release_gate_open: false, evaluated_at: Time.current)

    error = assert_raises(ReleaseDeployer::Denied) { @deployer.apply!("rev-c") }

    assert_equal "rev-c", error.revision
    assert_empty @target.events
    denied = @shard.audit_logs.find_by!(action: "deployment_denied")
    assert denied.authentic?
    assert AuditLog.chain_intact?(@shard)
  end

  test "an unavailable audit store blocks a new apply before the target is mutated" do
    AuditLog.stub(:record!, ->(**) { raise AuditLog::PersistenceError, "disk full" }) do
      assert_raises(AuditLog::PersistenceError) { @deployer.apply!("rev-a") }
    end

    assert_nil @target.current_revision
    assert_empty @target.events
  end

  test "an outcome audit failure compensates a revision that was just applied" do
    record = AuditLog.method(:record!)
    AuditLog.stub(:record!, lambda { |**attrs|
      raise AuditLog::PersistenceError, "disk full" if attrs.fetch(:action) == "deployment_applied"

      assert_empty @target.events
      record.call(**attrs)
    }) do
      assert_raises(AuditLog::PersistenceError) { @deployer.apply!("rev-a") }
    end

    assert_nil @target.current_revision
    assert_equal [[:apply, "rev-a"], [:remove]], @target.events
    assert @shard.audit_logs.exists?(action: "deployment_requested")
  end

  test "emergency rollback still restores service if the outcome audit is unavailable" do
    @deployer.apply!("rev-a")
    @deployer.apply!("rev-b")

    AuditLog.stub(:record!, ->(**) { raise AuditLog::PersistenceError, "disk full" }) do
      assert_raises(AuditLog::PersistenceError) { @deployer.rollback! }
    end

    assert_equal "rev-a", @target.current_revision
    assert_equal [:rollback], @target.events.last
  end

  class MemoryTarget
    attr_reader :events

    def initialize
      @revisions = []
      @events = []
    end

    def current_revision
      @revisions.last
    end

    def apply!(revision)
      @events << [:apply, revision]
      @revisions << revision
      revision
    end

    def rollback!
      @events << [:rollback]
      raise "nothing to restore" if @revisions.size < 2

      @revisions.pop
      @revisions.last
    end

    def remove!
      @events << [:remove]
      @revisions.clear
    end
  end
end
