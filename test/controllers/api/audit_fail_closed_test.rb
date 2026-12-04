# frozen_string_literal: true

require "test_helper"

class Api::AuditFailClosedTest < ActionDispatch::IntegrationTest
  setup do
    @previous_demo = ENV["ALLOW_DEMO_ENDPOINTS"]
    ENV["ALLOW_DEMO_ENDPOINTS"] = "true"
    @shard = Shard.create!(name: "fail-closed-#{SecureRandom.hex(4)}")
    @incident = @shard.incidents.create!(
      title: "Audit must persist",
      severity_label: "severity::2",
      status: "active"
    )
    AgentConfig.toggle!("healing", true)
  end

  teardown do
    ENV["ALLOW_DEMO_ENDPOINTS"] = @previous_demo
  end

  test "an acknowledge is rolled back when the audit record cannot be stored" do
    with_audit_outage do
      post "/api/incidents/#{@incident.id}/acknowledge", as: :json
    end

    assert_response :service_unavailable
    body = response.parsed_body
    assert_equal "audit_unavailable", body.fetch("error")
    refute_includes body.fetch("message"), "disk full"
    assert_equal "active", @incident.reload.status
    assert_equal 0, @shard.audit_logs.where(action: "incident_acknowledged").count
  end

  test "an agent toggle is rolled back when the audit record cannot be stored" do
    with_audit_outage do
      post "/api/agents/healing/toggle", params: { enabled: false }, as: :json
    end

    assert_response :service_unavailable
    assert_equal "audit_unavailable", response.parsed_body.fetch("error")
    assert AgentConfig.enabled?("healing")
  end

  private

  def with_audit_outage
    AuditLog.stub(:record!, ->(**) { raise AuditLog::PersistenceError, "disk full" }) do
      yield
    end
  end
end
