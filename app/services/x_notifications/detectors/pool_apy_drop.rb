# frozen_string_literal: true

module XNotifications
  module Detectors
    class PoolApyDrop < Base
      def call
        audits = update_audits(StakePool, %i[average_apy])
        pools = StakePool.where(id: audits.map(&:auditable_id)).index_by(&:id)

        audits.each do |audit|
          before, after = audit.audited_changes["average_apy"]
          next if before.nil? || after.nil?
          next if before.to_f - after.to_f < X_POOL_APY_MIN_DROP

          enqueue(
            reference_key: "pool_apy_drop:#{audit.id}",
            metadata: { "audit_id" => audit.id, "stake_pool_id" => audit.auditable_id },
            message: "#{pools[audit.auditable_id].name} APY dropped from #{format_percent(before)} to #{format_percent(after)}."
          )
        end
      end
    end
  end
end
