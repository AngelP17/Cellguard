# frozen_string_literal: true

require "test_helper"

class RemediationFailureTest < ActiveSupport::TestCase
  setup do
    @shard = Shard.create!(name: "remediation-#{SecureRandom.hex(4)}")
    @shard.incidents.create!(
      title: "Worker down",
      severity_label: "severity::1",
      status: "active"
    )
    @real = XyopsConnection.create!(
      name: "remediation-real-#{SecureRandom.hex(4)}",
      base_url: "http://xyops.invalid",
      config: { "mode" => "real", "api_key" => "test-key-1234567890", "group" => "main" }
    )
  end

  test "a client rejection is audited and does not report success" do
    client = Xyops::Client.new(connection: @real, http_client: ->(*) { { "code" => 9, "description" => "event missing" } })
    error = assert_raises(Xyops::RemediationRunner::ExecutionError) do
      Xyops::RemediationRunner.new(client: client, shard: @shard, actor: "ops").request_remediation!(
        workflow_name: "restart-print-worker",
        justification: "restart the worker",
        force: true
      )
    end

    assert_equal "remediation execution failed", error.message
    failed = @shard.audit_logs.find_by!(action: "xyops_remediation_failed")
    assert failed.authentic?
    refute_includes failed.metadata.to_json, "event missing"
    assert AuditLog.chain_intact?(@shard)
  end

  test "a transport failure is audited as a remediation failure" do
    client = Xyops::Client.new(connection: @real, http_client: ->(*) { raise "connection refused" })
    assert_raises(Xyops::RemediationRunner::ExecutionError) do
      Xyops::RemediationRunner.new(client: client, shard: @shard, actor: "ops").request_remediation!(
        workflow_name: "restart-print-worker",
        justification: "restart the worker",
        force: true
      )
    end
    assert @shard.audit_logs.find_by!(action: "xyops_remediation_failed").authentic?
  end

  test "an audit outage refuses the remediation before the client is called" do
    calls = 0
    client = Object.new
    client.define_singleton_method(:stub_mode?) { true }
    client.define_singleton_method(:trigger_remediation!) { |**| calls += 1 }
    runner = Xyops::RemediationRunner.new(client: client, shard: @shard, actor: "ops")

    AuditLog.stub(:record!, ->(**) { raise AuditLog::PersistenceError, "disk full" }) do
      assert_raises(AuditLog::PersistenceError) do
        runner.request_remediation!(workflow_name: "restart-print-worker", justification: "restart")
      end
    end
    assert_equal 0, calls
  end

  test "approval is required outside demo mode and the pending request is signed" do
    client = Xyops::Client.new(connection: @real)
    result = Xyops::RemediationRunner.new(client: client, shard: @shard, actor: "operator").request_remediation!(
      workflow_name: "restart-print-worker",
      justification: "needs a person"
    )

    assert_equal "approval_required", result.fetch(:status)
    row = @shard.audit_logs.find(result.fetch(:audit_log_id))
    assert_equal "xyops_remediation_approval_required", row.action
    assert row.authentic?
    assert XyopsJobLink.where(incident: @shard.incidents, role: "remediation").exists?
  end

  test "a snapshot failure still records the completed remediation" do
    Xyops::Simulator.seed_workflows!
    client = Xyops::Client.new(connection: XyopsConnection.ensure_default_stub!)
    client.define_singleton_method(:capture_snapshot) { |**| raise "snapshot unavailable" }
    result = Xyops::RemediationRunner.new(client: client, shard: @shard, actor: "ops").request_remediation!(
      workflow_name: "restart-print-worker",
      justification: "restart"
    )

    assert_equal "completed", result.fetch(:status)
    row = @shard.audit_logs.find(result.fetch(:audit_log_id))
    assert_equal "xyops_remediation_triggered", row.action
    assert row.authentic?
  end

  test "a missing shard fails closed" do
    client = Object.new
    client.define_singleton_method(:stub_mode?) { true }
    client.define_singleton_method(:trigger_remediation!) { |**| flunk "client was called" }
    assert_raises(AuditLog::PersistenceError) do
      Xyops::RemediationRunner.new(client: client, shard: nil, actor: "ops").request_remediation!(
        workflow_name: "restart-print-worker",
        params: { shard: "missing-#{SecureRandom.hex(4)}" },
        justification: "restart"
      )
    end
  end
end
