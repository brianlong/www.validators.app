# frozen_string_literal: true

module XNotifications
  module Detectors
    class RepeatOffenders < Base
      def call
        epoch = report_epoch
        return unless epoch

        reference_key = "repeat_offenders:#{@network}:#{epoch}"
        return if XPost.exists?(reference_key: reference_key)

        offenders = repeat_offenders(epoch)
        return if offenders.empty?

        enqueue(reference_key: reference_key, metadata: { "epoch" => epoch }, message: message(epoch, offenders))
      end

      private

      def repeat_offenders(epoch)
        epochs_by_validator = CommissionHistory.where(network: @network)
                                               .where("epoch <= ?", epoch)
                                               .where("commission_after - commission_before >= ?", X_COMMISSION_MIN_INCREASE)
                                               .where(validator_id: rugged_validator_ids(epoch))
                                               .distinct
                                               .pluck(:validator_id, :epoch)
                                               .group_by(&:first)
                                               .transform_values { |rows| rows.map(&:last).to_set }

        validators = Validator.includes(:validator_score_v1).where(id: epochs_by_validator.keys).index_by(&:id)

        epochs_by_validator.filter_map do |validator_id, epochs|
          since = streak_start(epochs, epoch)
          next if epoch - since + 1 < X_REPEAT_OFFENDER_MIN_EPOCHS

          { validator: validators[validator_id], since: since }
        end.sort_by { |offender| -offender[:validator].active_stake }
      end

      def rugged_validator_ids(epoch)
        CommissionHistory.where(network: @network, epoch: epoch)
                         .where("commission_after - commission_before >= ?", X_COMMISSION_MIN_INCREASE)
                         .distinct
                         .pluck(:validator_id)
      end

      def streak_start(epochs, epoch)
        since = epoch
        since -= 1 while epochs.include?(since - 1)
        since
      end

      def message(epoch, offenders)
        total_stake = offenders.sum { |offender| offender[:validator].active_stake }
        items = offenders.map do |offender|
          "#{validator_label(offender[:validator])} (every epoch since #{offender[:since]})"
        end

        join_within_limit(
          "Epoch #{epoch} repeat commission offenders\n\n",
          items,
          ". #{format_sol(total_stake)} SOL delegated to them."
        )
      end
    end
  end
end
