# frozen_string_literal: true

module XNotifications
  module Detectors
    class CommissionRugReport < Base
      def call
        epoch = report_epoch
        return unless epoch

        reference_key = "commission_rug_report:#{@network}:#{epoch}"
        return if XPost.exists?(reference_key: reference_key)

        increases = commission_increases(epoch)
        return if increases.empty?

        enqueue(reference_key: reference_key, metadata: { "epoch" => epoch }, message: message(epoch, increases))
      end

      private

      def commission_increases(epoch)
        CommissionHistory.where(network: @network, epoch: epoch)
                         .where("commission_after - commission_before >= ?", X_COMMISSION_MIN_INCREASE)
                         .includes(validator: :validator_score_v1)
                         .group_by(&:validator)
                         .map do |validator, histories|
                           {
                             validator: validator,
                             before: histories.map(&:commission_before).min,
                             after: histories.map(&:commission_after).max
                           }
                         end
                         .sort_by { |increase| -increase[:validator].active_stake }
      end

      def message(epoch, increases)
        total_stake = increases.sum { |increase| increase[:validator].active_stake }
        items = increases.map do |increase|
          "#{validator_label(increase[:validator])} #{format_commission(increase[:before])} → #{format_commission(increase[:after])}"
        end

        join_within_limit(
          "Epoch #{epoch} commission report\n\n#{increases.size} commission #{'increase'.pluralize(increases.size)}: ",
          items,
          ". #{format_sol(total_stake)} SOL delegated to them."
        )
      end
    end
  end
end
