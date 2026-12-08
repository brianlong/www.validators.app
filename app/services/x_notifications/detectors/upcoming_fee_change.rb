# frozen_string_literal: true

module XNotifications
  module Detectors
    class UpcomingFeeChange < Base
      FEES = {
        "next_manager_fee" => ["manager fee", :manager_fee],
        "next_withdrawal_fee" => ["withdrawal fee", :withdrawal_fee]
      }.freeze

      def call
        audits = update_audits(StakePool, FEES.keys)
        pools = StakePool.where(id: audits.map(&:auditable_id)).index_by(&:id)

        audits.each do |audit|
          pool = pools[audit.auditable_id]
          changes = upcoming_changes(audit, pool)
          next if changes.empty?

          enqueue(
            reference_key: "upcoming_fee_change:#{audit.id}",
            metadata: { "audit_id" => audit.id, "stake_pool_id" => pool.id },
            message: "#{pool.name} will change its fees in an upcoming epoch: #{changes.join(', ')}."
          )
        end
      end

      private

      def upcoming_changes(audit, pool)
        FEES.filter_map do |attribute, (label, current_attribute)|
          _before, after = audit.audited_changes[attribute]
          current = pool.public_send(current_attribute)
          next if after.nil? || current.nil? || after.to_f == current.to_f

          "#{label} #{format_percent(current)} → #{format_percent(after)}"
        end
      end
    end
  end
end
