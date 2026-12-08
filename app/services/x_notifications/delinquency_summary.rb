# frozen_string_literal: true

module XNotifications
  class DelinquencySummary
    include Formatting

    def initialize(events)
      @events = events
    end

    def message
      incidents = build_incidents
      total_stake = incidents.sum { |incident| incident[:active_stake] }

      join_within_limit(
        "Validator delinquency report\n\n#{incidents.size} #{'validator'.pluralize(incidents.size)} " \
        "with #{format_sol(total_stake)} SOL delegated stopped voting:\n",
        incidents.map { |incident| item(incident) },
        separator: "\n",
        more_separator: "\n"
      )
    end

    private

    def build_incidents
      @events.group_by { |event| [event.validator_id, event.metadata["started_at"]] }.map do |(_validator_id, started_at), events|
        ended_at = events.map { |event| event.metadata["ended_at"] }.compact.first

        {
          validator: events.first.validator,
          started_at: Time.zone.parse(started_at),
          ended_at: ended_at && Time.zone.parse(ended_at),
          active_stake: events.first.metadata["active_stake"].to_i
        }
      end.sort_by { |incident| -incident[:active_stake] }
    end

    def item(incident)
      duration = if incident[:ended_at]
                   format_duration(incident[:ended_at] - incident[:started_at])
                 else
                   "still delinquent (#{format_duration(Time.current - incident[:started_at])})"
                 end

      "• #{validator_label(incident[:validator])}: #{duration}, #{format_sol(incident[:active_stake])} SOL"
    end
  end
end
