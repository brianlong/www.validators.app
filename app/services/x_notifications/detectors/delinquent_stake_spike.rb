# frozen_string_literal: true

module XNotifications
  module Detectors
    class DelinquentStakeSpike < Base
      def call
        reference_key = "delinquent_stake_spike:#{@network}:#{Date.current}"
        return if XPost.exists?(reference_key: reference_key)

        peak = ClusterSamples.new(network: @network, since: lookback_start).call.max_by(&:delinquent_percent)
        return if peak.nil? || peak.delinquent_percent < X_DELINQUENT_STAKE_SPIKE_PERCENT

        enqueue(
          reference_key: reference_key,
          metadata: { "batch_uuid" => peak.batch_uuid, "percent" => peak.delinquent_percent.round(2) },
          message: "Delinquent stake on #{@network} peaked at #{format_percent(peak.delinquent_percent)} " \
                   "(#{format_sol(peak.delinquent_stake)} SOL) at #{peak.created_at.utc.strftime('%H:%M UTC')}."
        )
      end
    end
  end
end
