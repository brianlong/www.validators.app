# frozen_string_literal: true

module XNotifications
  module Detectors
    class PoolFeeChange < Base
      FEES = {
        "manager_fee" => "manager fee",
        "deposit_fee" => "deposit fee",
        "withdrawal_fee" => "withdrawal fee"
      }.freeze

      def call
        audits = update_audits(StakePool, FEES.keys)
        pools = StakePool.where(id: audits.map(&:auditable_id)).index_by(&:id)

        audits.each do |audit|
          changes = fee_changes(audit)
          next if changes.empty?

          enqueue(
            reference_key: "pool_fee_change:#{audit.id}",
            metadata: { "audit_id" => audit.id, "stake_pool_id" => audit.auditable_id },
            message: "#{pools[audit.auditable_id].name} changed its fees: #{changes.join(', ')}."
          )
        end
      end

      private

      def fee_changes(audit)
        FEES.filter_map do |attribute, label|
          before, after = audit.audited_changes[attribute]
          next if before.nil? || after.nil? || before.to_f == after.to_f

          "#{label} #{format_percent(before)} → #{format_percent(after)}"
        end
      end
    end
  end
end
