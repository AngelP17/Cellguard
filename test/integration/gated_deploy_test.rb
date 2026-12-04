# frozen_string_literal: true

require "test_helper"

class GatedDeployTest < ActionDispatch::IntegrationTest
  setup do
    @previous_demo = ENV["ALLOW_DEMO_ENDPOINTS"]
    @previous_classifier = ENV["CLASSIFIER_STUB"]
    ENV["ALLOW_DEMO_ENDPOINTS"] = "true"
    ENV["CLASSIFIER_STUB"] = "true"
    @shard = Shard.create!(name: "gated-deploy-#{SecureRandom.hex(4)}")
    @target = Deployment::DockerTarget.new(name: "cg-deploy-#{@shard.id}")
    @deployer = ReleaseDeployer.new(shard: @shard, target: @target)
  end

  teardown do
    ENV["ALLOW_DEMO_ENDPOINTS"] = @previous_demo
    ENV["CLASSIFIER_STUB"] = @previous_classifier
    @target&.remove!
  end

  test "a denied gate blocks the container and rollback restores the previous revision" do
    get "/api/release-gate/check", params: { shard: @shard.name }
    assert_response :ok

    @deployer.apply!("rev-a")
    @deployer.apply!("rev-b")
    assert_equal "rev-b", @target.running_revision
    assert @target.running?
    blocked_id = @target.container_id

    post "/api/inject-failures", params: { shard: @shard.name, total: 100, error_rate: 0.2 }, as: :json
    assert_response :success
    post "/api/evaluate", params: { shard: @shard.name }, as: :json
    assert_response :success
    get "/api/release-gate/check", params: { shard: @shard.name }
    assert_response :locked

    assert_raises(ReleaseDeployer::Denied) { @deployer.apply!("rev-c") }
    assert_equal blocked_id, @target.container_id
    assert_equal "rev-b", @target.running_revision

    assert_equal "rev-a", @deployer.rollback!
    assert_equal "rev-a", @target.running_revision
    assert @target.running?
    get "/api/release-gate/check", params: { shard: @shard.name }
    assert_response :locked

    @shard.job_stats.create!(
      queue_namespace: "default",
      period_start: 1.minute.ago,
      period_end: Time.current,
      job_count: 40_000,
      error_count: 0,
      latency_p95_ms: 80,
      meta: { synthetic_recovery: true }
    )
    XyopsWorkflowRun.where(status: "failed").where("started_at >= ?", 30.minutes.ago)
      .update_all(started_at: 31.minutes.ago)
    XyopsAlert.where(resolved_at: nil).update_all(resolved_at: Time.current, status: "resolved")
    post "/api/evaluate", params: { shard: @shard.name }, as: :json
    assert_response :success
    get "/api/release-gate/check", params: { shard: @shard.name }
    assert_response :ok

    @deployer.apply!("rev-d")
    assert_equal "rev-d", @target.running_revision
    assert @target.running?
    %w[deployment_requested deployment_applied deployment_denied deployment_rolled_back].each do |action|
      assert @shard.audit_logs.where(action: action).exists?, "missing #{action}"
    end
    assert @shard.audit_logs.all?(&:authentic?)
    assert AuditLog.chain_intact?(@shard)
  end
end
