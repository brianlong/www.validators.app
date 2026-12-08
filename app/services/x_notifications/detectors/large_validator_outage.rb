# frozen_string_literal: true

module XNotifications
  module Detectors
    class LargeValidatorOutage < Base
      def call
        DelinquencyIncidents.new(network: @network, min_stake_sol: X_LARGE_OUTAGE_MIN_STAKE_SOL).call.each do |incident|
          enqueue(
            reference_key: "large_validator_outage:#{incident.validator.id}:#{incident.started_at.to_i}",
            validator: incident.validator,
            metadata: incident.metadata
          )
        end
      end

      def render(x_post)
        started_at = Time.zone.parse(x_post.metadata["started_at"])
        ended_at = x_post.metadata["ended_at"] && Time.zone.parse(x_post.metadata["ended_at"])
        prefix = "Large validator outage: #{validator_label(x_post.validator)} " \
                 "with #{format_sol(x_post.metadata['active_stake'])} SOL delegated"

        if ended_at
          "#{prefix} was delinquent for #{format_duration(ended_at - started_at)}."
        else
          "#{prefix} has been delinquent for #{format_duration(Time.current - started_at)}."
        end
      end
    end
  end
end
