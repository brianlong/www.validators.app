# frozen_string_literal: true

module XNotifications
  module Detectors
    class DelinquencyResolved < Base
      def call
        DelinquencyIncidents.new(network: @network, min_stake_sol: X_DELINQUENCY_MIN_STAKE_SOL, max_age_hours: nil).call.each do |incident|
          next unless incident.ended_at

          enqueue(
            reference_key: "delinquency_resolved:#{incident.validator.id}:#{incident.started_at.to_i}",
            validator: incident.validator,
            parent: XPost.find_by(reference_key: DelinquencyStarted.reference_key(incident)),
            metadata: incident.metadata
          )
        end
      end

      def render(x_post)
        duration = Time.zone.parse(x_post.metadata["ended_at"]) - Time.zone.parse(x_post.metadata["started_at"])

        "#{validator_label(x_post.validator)} is voting again after #{format_duration(duration)}."
      end

      def stale?(x_post)
        x_post.parent.present? && x_post.parent.status.in?(UNPUBLISHABLE_PARENT_STATUSES)
      end
    end
  end
end
