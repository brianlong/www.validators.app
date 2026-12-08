# frozen_string_literal: true

module XNotifications
  module Detectors
    class SoftwareVersionAdoption < Base
      def call
        stakes = ValidatorScoreV1.where(network: @network)
                                 .where("active_stake > 0")
                                 .where.not(software_version: [nil, ""])
                                 .group(:software_client, :software_version)
                                 .sum(:active_stake)
        total_stake = stakes.values.sum
        return if total_stake.zero?

        stakes.group_by { |(client, _version), _stake| client }.each do |client, client_stakes|
          enqueue_milestone(client, client_stakes.to_h, total_stake)
        end
      end

      private

      def enqueue_milestone(client, client_stakes, total_stake)
        versions = client_stakes.keys.map(&:last).select { |version| ValidatorSoftwareVersion.valid_software_version?(version) }
        return if versions.empty?

        client_total = client_stakes.values.sum
        return if client_total.to_f / total_stake * 100 < X_SOFTWARE_VERSION_MIN_CLIENT_SHARE

        latest = versions.max_by { |version| Gem::Version.new(version) }
        share = client_stakes[[client, latest]].to_f / client_total * 100
        milestone = X_SOFTWARE_VERSION_MILESTONES.select { |value| share >= value }.max
        return unless milestone

        total_share = client_stakes[[client, latest]].to_f / total_stake * 100

        enqueue(
          reference_key: "software_version_adoption:#{@network}:#{client}:#{latest}:#{milestone}",
          metadata: { "client" => client, "version" => latest, "milestone" => milestone },
          message: "#{client} #{latest} now runs on #{milestone}%+ of #{client} stake " \
                   "(#{format_percent(total_share)} of total #{@network} stake)."
        )
      end
    end
  end
end
