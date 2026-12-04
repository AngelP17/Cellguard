require "test_helper"
require "fileutils"

class GateProofTest < ActionDispatch::IntegrationTest
  setup do
    @previous_demo = ENV["ALLOW_DEMO_ENDPOINTS"]
    @previous_classifier = ENV["CLASSIFIER_STUB"]
    ENV["ALLOW_DEMO_ENDPOINTS"] = "true"
    ENV["CLASSIFIER_STUB"] = "true"
  end

  teardown do
    ENV["ALLOW_DEMO_ENDPOINTS"] = @previous_demo
    ENV["CLASSIFIER_STUB"] = @previous_classifier
  end

  test "gates a simulated degradation until fresh healthy observations restore the budget" do
    @steps = %w[baseline degradation locked simulated_remediation reopened audit].to_h { |name| [name, "NOT_RUN"] }
    shard = Shard.create!(name: "proof-#{SecureRandom.hex(6)}")
    gate = "/api/release-gate/check"
    check("baseline") do
      get gate, params: { shard: shard.name }
      assert_response :ok
      assert_equal true, response.parsed_body.fetch("allowed")
    end

    check("degradation") do
      post "/api/inject-failures", params: { shard: shard.name, total: 100, error_rate: 0.2 }, as: :json
      assert_response :success
      assert_equal 20, shard.job_stats.sum(:error_count)
      post "/api/evaluate", params: { shard: shard.name }, as: :json
      assert_response :success
      assert_equal false, response.parsed_body.dig("budget", "gate_open")
    end

    check("locked") do
      get gate, params: { shard: shard.name }
      assert_response :locked
      assert_equal false, response.parsed_body.fetch("allowed")
      assert_equal "shipping-label-printer-check", response.parsed_body.dig("xyops_evidence", "failed_job")
    end

    check("simulated_remediation") do
      client = Xyops::Client.new(connection: XyopsConnection.ensure_default_stub!)
      assert client.stub_mode?
      @remediation = Xyops::RemediationRunner.new(client: client, shard: shard, actor: "proof-operator")
        .request_remediation!(workflow_name: "restart-print-worker", justification: "Restart simulated worker")
      run = XyopsWorkflowRun.find_by!(external_id: @remediation.fetch(:run_id))
      assert_equal "succeeded", run.status
      assert XyopsJobLink.where(incident: shard.incidents, xyops_workflow_run_id: run.id, role: "remediation").exists?
    end

    check("reopened") do
      shard.job_stats.create!(queue_namespace: "default", period_start: 1.minute.ago, period_end: Time.current,
        job_count: 40_000, error_count: 0, latency_p95_ms: 80, meta: { synthetic_recovery: true })
      post "/api/evaluate", params: { shard: shard.name }, as: :json
      assert_response :success
      get gate, params: { shard: shard.name }
      assert_response :ok
      assert_equal true, response.parsed_body.fetch("allowed")
    end

    check("audit") do
      row = shard.audit_logs.find(@remediation.fetch(:audit_log_id))
      assert_equal "xyops_remediation_triggered", row.action
      assert_equal "proof-operator", row.actor
      assert_equal @remediation.fetch(:run_id), row.metadata.dig("result", "run_id")
      assert row.authentic?
      assert AuditLog.chain_intact?(shard)
      assert_equal 2, shard.audit_logs.where(action: "evaluation_run").count
    end
  ensure
    if (path = ENV["GATE_PROOF_PATH"])
      FileUtils.mkdir_p(File.dirname(path))
      steps = @steps.map { |name, status| { name: name, status: status } }
      File.write(path, JSON.pretty_generate({ simulator: true, passed: @steps.values.all?("PASS"), steps: steps }) + "\n")
    end
  end

  private

  def check(name)
    @steps[name] = "FAIL"
    yield
    @steps[name] = "PASS"
  ensure
    puts "#{@steps[name]} #{name}" if ENV["GATE_PROOF_PATH"]
  end
end
