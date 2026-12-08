# frozen_string_literal: true

module XNotifications
  module Detectors
    class MevCommissionChange < Base
      BPS_PER_PERCENT = 100

      def call
        reference_key = "mev_commission_change:#{@network}:#{Date.current}"
        return if XPost.exists?(reference_key: reference_key)

        increases = mev_increases
        return if increases.empty?

        enqueue(reference_key: reference_key, metadata: { "audit_ids" => increases.map { |i| i[:audit_id] } }, message: message(increases))
      end

      private

      def mev_increases
        audits = update_audits(Validator, %i[jito_commission])
        validators = Validator.includes(:validator_score_v1).where(id: audits.map(&:auditable_id)).index_by(&:id)

        audits.filter_map do |audit|
          before, after = audit.audited_changes["jito_commission"]
          next if before.nil? || after.nil?
          next if after - before < X_MEV_COMMISSION_MIN_CHANGE_BPS

          { audit_id: audit.id, validator: validators[audit.auditable_id], before: before, after: after }
        end.sort_by { |increase| -increase[:validator].active_stake }
      end

      def message(increases)
        total_stake = increases.uniq { |increase| increase[:validator].id }.sum { |increase| increase[:validator].active_stake }
        items = increases.map do |increase|
          "#{validator_label(increase[:validator])} " \
          "#{format_percent(increase[:before].to_f / BPS_PER_PERCENT)} → #{format_percent(increase[:after].to_f / BPS_PER_PERCENT)}"
        end

        join_within_limit(
          "MEV commission increases in the last #{X_DETECTION_LOOKBACK_HOURS}h: ",
          items,
          ". #{format_sol(total_stake)} SOL delegated to them."
        )
      end
    end
  end
end
