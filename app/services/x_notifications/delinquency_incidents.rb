# frozen_string_literal: true

module XNotifications
  class DelinquencyIncidents
    Incident = Struct.new(:validator, :started_at, :ended_at, :active_stake, keyword_init: true) do
      def duration
        (ended_at || Time.current) - started_at
      end

      def metadata
        {
          "started_at" => started_at.iso8601,
          "ended_at" => ended_at&.iso8601,
          "active_stake" => active_stake
        }
      end
    end

    def initialize(network:, min_stake_sol:, since: X_DETECTION_LOOKBACK_HOURS.hours.ago, max_age_hours: X_DELINQUENCY_MAX_AGE_HOURS)
      @network = network
      @min_stake = min_stake_sol * Formatting::LAMPORTS_PER_SOL
      @since = since
      @max_age_hours = max_age_hours
    end

    def call
      validators = candidate_validators.index_by(&:account)
      return [] if validators.empty?

      delinquent_accounts(validators.keys).flat_map { |account| incidents_for(validators[account]) }
                                          .select { |incident| reportable?(incident) }
    end

    private

    def candidate_validators
      Validator.joins(:validator_score_v1)
               .includes(:validator_score_v1)
               .where(network: @network)
               .where("validator_score_v1s.active_stake >= ?", @min_stake)
    end

    def delinquent_accounts(accounts)
      ValidatorHistory.where(network: @network, account: accounts, delinquent: true)
                      .where("created_at >= ?", @since)
                      .distinct
                      .pluck(:account)
    end

    def incidents_for(validator)
      rows = ValidatorHistory.where(network: @network, account: validator.account)
                             .where("created_at >= ?", @since)
                             .order(:created_at)
                             .pluck(:created_at, :delinquent, :active_stake)
      incidents = []
      current = nil

      rows.each_with_index do |(created_at, delinquent, active_stake), index|
        if delinquent && current.nil?
          started_at = index.zero? ? started_before(validator, created_at) : created_at
          current = Incident.new(validator: validator, started_at: started_at, active_stake: active_stake || validator.active_stake)
        elsif !delinquent && current
          current.ended_at = created_at
          incidents << current
          current = nil
        end
      end

      incidents << current if current
      incidents
    end

    def started_before(validator, first_delinquent_at)
      histories = ValidatorHistory.where(network: @network, account: validator.account)
      last_voting_at = histories.where(delinquent: false).where("created_at < ?", first_delinquent_at).maximum(:created_at)
      return first_delinquent_at unless last_voting_at

      histories.where(delinquent: true).where("created_at > ?", last_voting_at).minimum(:created_at) || first_delinquent_at
    end

    def reportable?(incident)
      return false if incident.duration < X_DELINQUENCY_MIN_MINUTES.minutes

      @max_age_hours.nil? || incident.started_at >= @max_age_hours.hours.ago
    end
  end
end
