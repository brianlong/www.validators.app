# frozen_string_literal: true

module XNotifications
  class ClusterSamples
    Sample = Struct.new(:batch_uuid, :created_at, :root_block, :delinquent_stake, :total_stake, keyword_init: true) do
      def delinquent_percent
        return 0.0 if total_stake.to_i.zero?

        delinquent_stake.to_f / total_stake * 100
      end
    end

    def initialize(network:, since:, limit: X_CLUSTER_SAMPLE_BATCHES)
      @network = network
      @since = since
      @limit = limit
    end

    def call
      batches = sampled_batches
      return [] if batches.empty?

      uuids = batches.map(&:first)
      histories = ValidatorHistory.where(network: @network, batch_uuid: uuids)
      roots = histories.group(:batch_uuid).maximum(:root_block)
      stakes = histories.group(:batch_uuid, :delinquent).sum(:active_stake)

      batches.filter_map do |uuid, created_at|
        next unless roots[uuid]

        delinquent_stake = stakes.fetch([uuid, true], 0)
        Sample.new(
          batch_uuid: uuid,
          created_at: created_at,
          root_block: roots[uuid],
          delinquent_stake: delinquent_stake,
          total_stake: delinquent_stake + stakes.fetch([uuid, false], 0)
        )
      end
    end

    private

    def sampled_batches
      batches = Batch.where(network: @network)
                     .where.not(gathered_at: nil)
                     .where("created_at >= ?", @since)
                     .order(:created_at)
                     .pluck(:uuid, :created_at)
      step = [(batches.size.to_f / @limit).ceil, 1].max

      batches.each_slice(step).map(&:first)
    end
  end
end
