require "test_helper"

class Api::ReleaseGateEvidenceScopeTest < ActionDispatch::IntegrationTest
  test "locked shard only reports explicitly linked evidence" do
    connection = XyopsConnection.ensure_default_stub!
    other = Shard.create!(name: "other-evidence-#{SecureRandom.hex(4)}")
    target = Shard.create!(name: "target-evidence-#{SecureRandom.hex(4)}")
    [other, target].each do |shard|
      shard.create_error_budget!(
        slo_target: 0.999, window_days: 30, window_start: Time.current,
        budget_consumed: 1, budget_remaining: 0, current_burn_rate: 10,
        release_gate_open: false, evaluated_at: Time.current
      )
    end
    unrelated = XyopsSnapshot.create!(
      connection: connection, server_id: "synthetic-unrelated",
      captured_at: Time.current, cpu_pct: 87, mem_pct: 81
    )
    XyopsJobLink.create!(error_budget: other.error_budget,
      snapshot: unrelated, role: "evidence")
    get "/api/release-gate/check", params: { shard: target.name }
    assert_response :locked
    assert_equal({}, response.parsed_body.fetch("xyops_evidence"))

    own = XyopsSnapshot.create!(
      connection: connection, server_id: "synthetic-own",
      captured_at: 1.minute.ago, cpu_pct: 23, mem_pct: 24
    )
    XyopsJobLink.create!(error_budget: target.error_budget,
      snapshot: own, role: "evidence")
    get "/api/release-gate/check", params: { shard: target.name }
    assert_response :locked
    assert_equal "synthetic-own", response.parsed_body.dig("xyops_evidence", "server")
    assert_equal 23.0, response.parsed_body.dig("xyops_evidence", "snapshot", "cpu_percent")
  end
end
