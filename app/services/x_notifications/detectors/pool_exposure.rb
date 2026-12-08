# frozen_string_literal: true

module XNotifications
  module Detectors
    class PoolExposure < Base
      def call
        return unless current_epoch

        reference_key = "pool_exposure:#{@network}:#{current_epoch.epoch}"
        return if XPost.exists?(reference_key: reference_key)

        exposures = pool_exposures
        return if exposures.empty?

        enqueue(reference_key: reference_key, metadata: { "epoch" => current_epoch.epoch }, message: message(exposures))
      end

      private

      def pool_exposures
        stakes = StakeAccount.where(network: @network, validator_id: bad_validator_ids, deactivation_epoch: nil)
                             .where.not(stake_pool_id: nil)
                             .pluck(:stake_pool_id, :validator_id, :delegated_stake)
                             .group_by(&:first)

        StakePool.where(id: stakes.keys).filter_map do |pool|
          rows = stakes[pool.id]
          stake = rows.sum { |row| row.last.to_i }
          next if stake < lamports(X_POOL_EXPOSURE_MIN_STAKE_SOL)

          { pool: pool, stake: stake, validators_count: rows.map(&:second).uniq.size }
        end.sort_by { |exposure| -exposure[:stake] }
      end

      def bad_validator_ids
        delinquent_ids = ValidatorScoreV1.where(network: @network, delinquent: true).pluck(:validator_id)
        rug_ids = CommissionHistory.where(network: @network, epoch: current_epoch.epoch - 1..current_epoch.epoch)
                                   .where("commission_after - commission_before >= ?", X_COMMISSION_MIN_INCREASE)
                                   .pluck(:validator_id)

        (delinquent_ids + rug_ids).uniq
      end

      def message(exposures)
        items = exposures.map do |exposure|
          "#{exposure[:pool].name}: #{format_sol(exposure[:stake])} SOL on " \
          "#{exposure[:validators_count]} #{'validator'.pluralize(exposure[:validators_count])}"
        end

        join_within_limit(
          "Stake pool exposure to delinquent or commission-rugging validators\n\n",
          items,
          separator: "\n",
          more_separator: "\n"
        )
      end
    end
  end
end
