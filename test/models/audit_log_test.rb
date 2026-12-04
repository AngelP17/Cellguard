# frozen_string_literal: true

require "test_helper"

class AuditLogTest < ActiveSupport::TestCase
  setup do
    @shard = Shard.create!(name: "audit-#{SecureRandom.hex(4)}")
    @previous_key = ENV["CELLGUARD_AUDIT_HMAC_KEY"]
    ENV.delete("CELLGUARD_AUDIT_HMAC_KEY")
  end

  teardown do
    if @previous_key
      ENV["CELLGUARD_AUDIT_HMAC_KEY"] = @previous_key
    else
      ENV.delete("CELLGUARD_AUDIT_HMAC_KEY")
    end
  end

  test "records are signed, chained, and rejected when rewritten" do
    ENV["CELLGUARD_AUDIT_HMAC_KEY"] = "a" * 32
    first = AuditLog.record!(shard: @shard, actor: "operator", action: "one", justification: "first", metadata: { n: 1 })
    second = AuditLog.record!(shard: @shard, actor: "operator", action: "two", justification: "second", metadata: { n: 2 })

    assert_equal 1, first.sequence
    assert_equal "", first.prev_digest
    assert_equal first.record_digest, second.prev_digest
    assert first.reload.authentic?
    assert second.reload.authentic?
    assert AuditLog.chain_intact?(@shard)

    second.update_columns(actor: "intruder")
    refute AuditLog.find(second.id).authentic?
    refute AuditLog.chain_intact?(@shard)
    assert_raises(AuditLog::PersistenceError) { second.update!(justification: "changed") }
    assert_equal "second", AuditLog.find(second.id).justification
  end

  test "stored timestamps and metadata round trip in the versioned record framing" do
    row = AuditLog.record!(
      shard: @shard,
      actor: "operator",
      action: "annotated",
      justification: "First line\nSecond line",
      metadata: { z: ["two", "three"], a: Date.new(2026, 12, 4) }
    ).reload

    ts = row.created_at.to_time.getutc.iso8601(6)
    encoded = JSON.generate([
      "cellguard.audit.record.v1",
      1, @shard.id, "operator", "annotated", "First line\nSecond line", "",
      { "a" => "2026-12-04", "z" => ["two", "three"] }, ts
    ])
    assert_equal Digest::SHA256.hexdigest(encoded), row.record_digest
    assert row.authentic?
    assert AuditLog.chain_intact?(@shard)
  end

  test "a configured key shorter than the minimum is rejected" do
    ENV["CELLGUARD_AUDIT_HMAC_KEY"] = "short"
    assert_raises(AuditLog::PersistenceError) do
      AuditLog.record!(shard: @shard, actor: "operator", action: "recorded", justification: "checked")
    end
    assert_empty @shard.audit_logs
  end

  test "a different signing key fails verification" do
    ENV["CELLGUARD_AUDIT_HMAC_KEY"] = "a" * 32
    row = AuditLog.record!(shard: @shard, actor: "operator", action: "signed", justification: "origin", metadata: {})
    assert row.authentic?

    ENV["CELLGUARD_AUDIT_HMAC_KEY"] = "b" * 32
    refute row.reload.authentic?
  end

  test "a shifted timestamp or a newline field boundary fails verification" do
    row = AuditLog.record!(
      shard: @shard,
      actor: "operator",
      action: "incident_resolved",
      justification: "approved\nby ops",
      metadata: { source: "test" }
    )
    assert row.reload.authentic?
    signed_at = row.created_at

    row.update_columns(created_at: 2.days.ago)
    refute AuditLog.find(row.id).authentic?

    row.update_columns(created_at: signed_at, action: "incident_resolved\napproved", justification: "by ops")
    refute AuditLog.find(row.id).authentic?
    refute AuditLog.chain_intact?(@shard)
  end

  test "deleting a middle record breaks the chain" do
    3.times do |index|
      AuditLog.record!(shard: @shard, actor: "operator", action: "step-#{index}", justification: "step", metadata: { index: index })
    end
    middle = @shard.audit_logs.order(:sequence).second
    AuditLog.where(id: middle.id).delete_all
    refute AuditLog.chain_intact?(@shard)
  end

  test "persistence errors from the database fail closed" do
    assert_raises(AuditLog::PersistenceError) do
      AuditLog.stub(:create!, ->(*_args, **_kwargs) { raise ActiveRecord::StatementInvalid, "disk full" }) do
        AuditLog.record!(shard: @shard, actor: "operator", action: "lost", justification: "nope", metadata: {})
      end
    end
    assert_equal 0, @shard.audit_logs.count
  end
end
