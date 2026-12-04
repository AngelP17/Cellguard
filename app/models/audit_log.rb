# frozen_string_literal: true

class AuditLog < ApplicationRecord
  class PersistenceError < StandardError; end

  belongs_to :shard

  validates :actor, :action, :justification, :created_at, :sequence, :record_digest, :signature, presence: true
  validates :sequence, uniqueness: { scope: :shard_id }

  before_validation :seal!, on: :create
  before_update :reject_mutation

  scope :recent, -> { order(created_at: :desc) }
  scope :by_actor, ->(actor) { where(actor: actor) }

  def self.record!(shard:, actor:, action:, justification:, metadata: {})
    create!(
      shard: shard,
      actor: actor,
      action: action,
      justification: justification,
      metadata: metadata || {}
    )
  rescue PersistenceError
    raise
  rescue ActiveRecord::ActiveRecordError => e
    raise PersistenceError, "audit persistence failed: #{e.class}"
  end

  def self.signing_key
    configured = ENV["CELLGUARD_AUDIT_HMAC_KEY"].to_s
    unless configured.empty?
      raise PersistenceError, "audit signing key must be at least 32 bytes" if configured.bytesize < 32

      return configured
    end

    seed = Rails.application.secret_key_base.to_s
    seed = ENV["SECRET_KEY_BASE"].to_s if seed.empty?
    raise PersistenceError, "audit signing key is not configured" if seed.empty?

    OpenSSL::HMAC.digest("SHA256", seed, "cellguard.audit.key.v1")
  end

  def self.chain_intact?(shard)
    # Without an external checkpoint this verifies only the retained prefix.
    previous = ""
    expected = 1
    where(shard: shard).order(:sequence).each do |row|
      return false unless row.sequence == expected
      return false unless same_secret?(row.prev_digest.to_s, previous)
      return false unless row.authentic?
      previous = row.record_digest
      expected += 1
    end
    true
  end

  def self.payload_digest(sequence:, shard_id:, actor:, action:, justification:, prev_digest:, metadata:, created_at:)
    # Frame typed fields separately and bind the timestamp to the authenticated record.
    payload = JSON.generate([
      "cellguard.audit.record.v1",
      sequence.to_i,
      shard_id.to_i,
      actor.to_s,
      action.to_s,
      justification.to_s,
      prev_digest.to_s,
      normalize(metadata || {}),
      created_at&.to_time&.getutc&.iso8601(6)
    ])
    Digest::SHA256.hexdigest(payload)
  end

  def self.canonical_json(value)
    JSON.generate(normalize(value || {}))
  end

  def self.normalize(value)
    case value
    when Hash
      value.each_with_object({}) { |(key, item), acc| acc[key.to_s] = normalize(item) }.sort.to_h
    when Array
      value.map { |item| normalize(item) }
    when Time, ActiveSupport::TimeWithZone, DateTime
      value.iso8601(6)
    when Date
      value.iso8601
    when BigDecimal
      value.to_s("F")
    else
      value
    end
  end

  def authentic?
    return false if signature.blank? || record_digest.blank?

    expected = self.class.payload_digest(
      sequence: sequence,
      shard_id: shard_id,
      actor: actor,
      action: action,
      justification: justification,
      prev_digest: prev_digest.to_s,
      metadata: metadata,
      created_at: created_at
    )
    return false unless self.class.same_secret?(record_digest, expected)

    mac = OpenSSL::HMAC.hexdigest("SHA256", self.class.signing_key, expected)
    self.class.same_secret?(signature, mac)
  end

  def self.same_secret?(left, right)
    left = left.to_s
    right = right.to_s
    return false unless left.bytesize == right.bytesize
    return true if left.empty?

    ActiveSupport::SecurityUtils.secure_compare(left, right)
  end

  private

  def seal!
    raise PersistenceError, "audit requires a persisted shard" unless shard&.persisted?

    lock_chain!
    previous = self.class.where(shard_id: shard_id).order(sequence: :desc).pick(:sequence, :record_digest)
    self.created_at ||= Time.current
    self.sequence = previous&.first.to_i + 1
    self.prev_digest = previous&.last.to_s
    self.metadata = JSON.parse(self.class.canonical_json(metadata))
    self.record_digest = self.class.payload_digest(
      sequence: sequence,
      shard_id: shard_id,
      actor: actor,
      action: action,
      justification: justification,
      prev_digest: prev_digest,
      metadata: metadata,
      created_at: created_at
    )
    self.signature = OpenSSL::HMAC.hexdigest("SHA256", self.class.signing_key, record_digest)
  end

  def lock_chain!
    return unless self.class.connection.adapter_name.match?(/postgres/i)

    shard.lock_budget_state!
    self.class.connection.execute("SELECT pg_advisory_xact_lock(8142001, #{shard_id.to_i})")
  end

  def reject_mutation
    raise PersistenceError, "audit logs are immutable"
  end
end
