# frozen_string_literal: true

module XNotifications
  module Detectors
    class DelinquencyStarted < Base
      def self.reference_key(incident)
        "delinquency_started:#{incident.validator.id}:#{incident.started_at.to_i}"
      end

      def call
        DelinquencyIncidents.new(network: @network, min_stake_sol: X_DELINQUENCY_MIN_STAKE_SOL).call.each do |incident|
          enqueue(
            reference_key: self.class.reference_key(incident),
            validator: incident.validator,
            metadata: incident.metadata
          )
        end
      end

      def render(x_post)
        started_at = Time.zone.parse(x_post.metadata["started_at"])
        ended_at = x_post.metadata["ended_at"] && Time.zone.parse(x_post.metadata["ended_at"])
        label = validator_label(x_post.validator)
        stake = format_sol(x_post.metadata["active_stake"])

        if ended_at
          "#{label} stopped voting for #{format_duration(ended_at - started_at)} with #{stake} SOL delegated."
        else
          "#{label} has stopped voting. Delinquent for #{format_duration(Time.current - started_at)} with #{stake} SOL delegated."
        end
      end
    end
  end
end
