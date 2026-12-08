# frozen_string_literal: true

require "test_helper"

module XNotifications
  module Detectors
    class NetworkDetectorsTest < ActiveSupport::TestCase
      LAMPORTS = 1_000_000_000

      setup do
        @validator = create(:validator, :mainnet)
        @other = create(:validator, :mainnet)
      end

      def sample(created_at, root_block, delinquent_stake: 0, total_stake: 100 * LAMPORTS)
        batch = create(:batch, network: "mainnet", gathered_at: created_at, created_at: created_at)
        create(:validator_history, validator: @validator, account: @validator.account, network: "mainnet", batch_uuid: batch.uuid,
                                   root_block: root_block, delinquent: false, active_stake: total_stake - delinquent_stake)
        return if delinquent_stake.zero?

        create(:validator_history, validator: @other, account: @other.account, network: "mainnet", batch_uuid: batch.uuid,
                                   root_block: root_block, delinquent: true, active_stake: delinquent_stake)
      end

      test "cluster halt detects stalled roots" do
        sample(60.minutes.ago, 1_000)
        sample(50.minutes.ago, 2_500)
        sample(40.minutes.ago, 2_500)
        sample(20.minutes.ago, 2_500)
        sample(10.minutes.ago, 4_000)

        ClusterHalt.new(network: "mainnet").call

        messages = XPost.where(kind: "cluster_halt").pluck(:message)
        assert_equal 1, messages.size
        assert_match(/\APossible mainnet halt: no new roots between .* and .* \(40 minutes\)\.\z/, messages.first)
      end

      test "cluster halt detects slowdown" do
        sample(60.minutes.ago, 1_000)
        sample(30.minutes.ago, 2_000)
        sample(1.minute.ago, 3_000)

        ClusterHalt.new(network: "mainnet").call

        assert_match(/\AMainnet slowdown: roots advanced at 0.5\d slots\/s/, XPost.find_by(kind: "cluster_halt").message)
      end

      test "delinquent stake spike reports peak above threshold" do
        sample(60.minutes.ago, 1_000, delinquent_stake: 2 * LAMPORTS)
        sample(30.minutes.ago, 2_000, delinquent_stake: 8 * LAMPORTS)

        DelinquentStakeSpike.new(network: "mainnet").call

        assert_match(/\ADelinquent stake on mainnet peaked at 8% \(8 SOL\) at \d\d:\d\d UTC\.\z/,
                     XPost.find_by(kind: "delinquent_stake_spike").message)
      end

      test "epoch summary describes previous epoch" do
        create(:epoch_wall_clock, network: "mainnet", epoch: 1075, created_at: 2.days.ago - 3.hours,
                                  total_active_stake: 400_000_000 * LAMPORTS, total_rewards: 120_000 * LAMPORTS)
        create(:epoch_wall_clock, network: "mainnet", epoch: 1076, created_at: 3.hours.ago)
        create(:validator_score_v1, validator: @validator, network: "mainnet", active_stake: 99 * LAMPORTS)
        create(:validator_score_v1, validator: @other, network: "mainnet", active_stake: LAMPORTS, delinquent: true)

        EpochSummary.new(network: "mainnet").call

        expected = "Epoch 1075 summary\n\nDuration: 2d 0h\nActive stake: 400.0M SOL\nRewards: 120.0K SOL\n" \
                   "Validators: 2 (1% of stake delinquent)"
        assert_equal expected, XPost.find_by(kind: "epoch_summary").message
      end

      test "software version adoption reports highest milestone of latest version" do
        create(:validator_score_v1, validator: @validator, network: "mainnet", software_client: "Agave",
                                    software_version: "3.0.12", active_stake: 70 * LAMPORTS)
        create(:validator_score_v1, validator: @other, network: "mainnet", software_client: "Agave",
                                    software_version: "3.0.11", active_stake: 30 * LAMPORTS)

        small_client = create(:validator, :mainnet)
        create(:validator_score_v1, validator: small_client, network: "mainnet", software_client: "Raiku",
                                    software_version: "4.0.3", active_stake: 1 * LAMPORTS)

        SoftwareVersionAdoption.new(network: "mainnet").call

        assert_equal ["Agave 3.0.12 now runs on 66%+ of Agave stake (69.31% of total mainnet stake)."],
                     XPost.where(kind: "software_version_adoption").pluck(:message)
      end
    end
  end
end
