# frozen_string_literal: true

class AddTamperEvidenceToAuditLogs < ActiveRecord::Migration[7.1]
  def up
    add_column :audit_logs, :sequence, :integer
    add_column :audit_logs, :prev_digest, :string, null: false, default: ""
    add_column :audit_logs, :record_digest, :string
    add_column :audit_logs, :signature, :string

    AuditLog.reset_column_information
    AuditLog.order(:shard_id, :id).group_by(&:shard_id).each_value do |rows|
      previous = ""
      rows.each_with_index do |row, index|
        sequence = index + 1
        metadata = AuditLog.normalize(row.metadata)
        digest = AuditLog.payload_digest(
          sequence: sequence,
          shard_id: row.shard_id,
          actor: row.actor,
          action: row.action,
          justification: row.justification,
          prev_digest: previous,
          metadata: metadata,
          created_at: row.created_at
        )
        signature = OpenSSL::HMAC.hexdigest("SHA256", AuditLog.signing_key, digest)
        row.update_columns(
          sequence: sequence,
          prev_digest: previous,
          record_digest: digest,
          signature: signature,
          metadata: metadata
        )
        previous = digest
      end
    end

    change_column_null :audit_logs, :sequence, false
    change_column_null :audit_logs, :record_digest, false
    change_column_null :audit_logs, :signature, false
    add_index :audit_logs, [:shard_id, :sequence], unique: true, name: "index_audit_logs_on_shard_id_and_sequence"
  end

  def down
    remove_index :audit_logs, name: "index_audit_logs_on_shard_id_and_sequence"
    remove_column :audit_logs, :sequence
    remove_column :audit_logs, :prev_digest
    remove_column :audit_logs, :record_digest
    remove_column :audit_logs, :signature
  end
end
