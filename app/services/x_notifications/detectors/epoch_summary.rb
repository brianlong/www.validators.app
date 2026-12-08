# frozen_string_literal: true

module XNotifications
  module Detectors
    class EpochSummary < Base
      def call
        epoch = report_epoch
        return unless epoch

        reference_key = "epoch_summary:#{@network}:#{epoch}"
        return if XPost.exists?(reference_key: reference_key)

        wall_clock = EpochWallClock.find_by(network: @network, epoch: epoch)
        return unless wall_clock

        enqueue(reference_key: reference_key, metadata: { "epoch" => epoch }, message: message(wall_clock))
      end

      private

      def message(wall_clock)
        lines = ["Epoch #{wall_clock.epoch} summary", ""]
        lines << "Duration: #{format_duration(current_epoch.created_at - wall_clock.created_at)}"
        lines << "Active stake: #{format_sol(wall_clock.total_active_stake)} SOL" if wall_clock.total_active_stake
        lines << "Rewards: #{format_sol(wall_clock.total_rewards)} SOL" if wall_clock.total_rewards
        lines << "Validators: #{validators_count} (#{format_percent(delinquent_percent)} of stake delinquent)"
        lines.join("\n")
      end

      def scores
        ValidatorScoreV1.where(network: @network).where("active_stake > 0")
      end

      def validators_count
        scores.count
      end

      def delinquent_percent
        total = scores.sum(:active_stake)
        return 0 if total.zero?

        scores.where(delinquent: true).sum(:active_stake).to_f / total * 100
      end
    end
  end
end
