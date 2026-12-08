# frozen_string_literal: true

require "test_helper"

module XNotifications
  module Detectors
    class StakePoolDetectorsTest < ActiveSupport::TestCase
      LAMPORTS = 1_000_000_000

      setup do
        @pool = create(
          :stake_pool,
          name: "Jito", network: "mainnet", manager_fee: 4, withdrawal_fee: 0.1, deposit_fee: 0, average_apy: 7.12
        )
        @validator_a = create(:validator, :mainnet)
        @validator_b = create(:validator, :mainnet)
        @validator_c = create(:validator, :mainnet)
      end

      def current_stake(pubkey, validator, sol, deactivation_epoch: nil)
        create(
          :stake_account,
          stake_pubkey: pubkey,
          network: "mainnet",
          epoch: 1076,
          stake_pool_id: @pool.id,
          validator_id: validator.id,
          delegated_stake: sol * LAMPORTS,
          deactivation_epoch: deactivation_epoch
        )
      end

      def previous_stake(pubkey, validator, sol)
        create(
          :stake_account_history,
          stake_pubkey: pubkey,
          network: "mainnet",
          epoch: 1075,
          stake_pool_id: @pool.id,
          validator_id: validator.id,
          delegated_stake: sol * LAMPORTS,
          deactivation_epoch: nil
        )
      end

      test "stake allocation report summarizes stake moved by pools" do
        previous_stake("a1", @validator_a, 100_000)
        previous_stake("a1", @validator_a, 100_000)
        previous_stake("b1", @validator_b, 50_000)
        current_stake("a1", @validator_a, 100_000, deactivation_epoch: 1076)
        current_stake("b1", @validator_b, 50_000)
        current_stake("c1", @validator_c, 30_000)
        current_stake("c2", @validator_c, 1_000)

        StakeAllocationReport.new(network: "mainnet").call

        x_post = XPost.find_by(kind: "stake_allocation_report")
        assert_equal "stake_allocation_report:mainnet:1076", x_post.reference_key
        assert_equal "Epoch 1076 stake pool report\n\nJito: +31.0K SOL to 1 validator, −100.0K SOL from 1 validator", x_post.message
      end

      test "stake allocation report skips changes below threshold" do
        previous_stake("a1", @validator_a, 100_000)
        current_stake("a1", @validator_a, 105_000)

        StakeAllocationReport.new(network: "mainnet").call

        assert_equal 0, XPost.count
      end

      test "pool fee change reports changed fees" do
        @pool.update!(manager_fee: 5, withdrawal_fee: 0.3)
        @pool.update!(average_apy: 7.0)

        PoolFeeChange.new(network: "mainnet").call

        assert_equal ["Jito changed its fees: manager fee 4% → 5%, withdrawal fee 0.1% → 0.3%."],
                     XPost.where(kind: "pool_fee_change").pluck(:message)
      end

      test "upcoming fee change reports scheduled fees" do
        @pool.update!(next_manager_fee: 6)

        UpcomingFeeChange.new(network: "mainnet").call

        assert_equal "Jito will change its fees in an upcoming epoch: manager fee 4% → 6%.",
                     XPost.find_by(kind: "upcoming_fee_change").message
      end

      test "pool apy drop reports drops above threshold" do
        @pool.update!(average_apy: 7.0)
        @pool.update!(average_apy: 6.2)

        PoolApyDrop.new(network: "mainnet").call

        assert_equal ["Jito APY dropped from 7% to 6.2%."], XPost.where(kind: "pool_apy_drop").pluck(:message)
      end

      test "pool exposure reports stake on delinquent and rugging validators" do
        create(:epoch_wall_clock, network: "mainnet", epoch: 1076)
        create(:validator_score_v1, validator: @validator_a, network: "mainnet", delinquent: true)
        create(:validator_score_v1, validator: @validator_b, network: "mainnet", delinquent: false)
        create(:commission_history, validator: @validator_b, network: "mainnet", epoch: 1076, commission_before: 0, commission_after: 100)
        current_stake("a1", @validator_a, 100_000)
        current_stake("b1", @validator_b, 20_000)
        current_stake("c1", @validator_c, 500_000)

        PoolExposure.new(network: "mainnet").call

        assert_equal "Stake pool exposure to delinquent or commission-rugging validators\n\nJito: 120.0K SOL on 2 validators",
                     XPost.find_by(kind: "pool_exposure").message
      end
    end
  end
end
