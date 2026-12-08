# frozen_string_literal: true

require "test_helper"

module XNotifications
  module Detectors
    class CommissionDetectorsTest < ActiveSupport::TestCase
      LAMPORTS = 1_000_000_000

      setup do
        create(:epoch_wall_clock, network: "mainnet", epoch: 1076, created_at: 3.hours.ago)
        @validator = create(:validator, :mainnet, name: "BlackMont")
        create(:validator_score_v1, validator: @validator, network: "mainnet", active_stake: 35_700 * LAMPORTS)
      end

      def rug(epoch, validator: @validator, before: 0, after: 100)
        create(
          :commission_history,
          validator: validator, network: "mainnet", epoch: epoch, commission_before: before, commission_after: after
        )
      end

      test "commission rug report lists increases from previous epoch" do
        rug(1075)
        rug(1075, before: 100, after: 0)
        rug(1076)

        CommissionRugReport.new(network: "mainnet").call

        x_post = XPost.find_by(kind: "commission_rug_report")
        assert_equal "commission_rug_report:mainnet:1075", x_post.reference_key
        assert_equal "Epoch 1075 commission report\n\n1 commission increase: BlackMont 0% → 100%. 35.7K SOL delegated to them.",
                     x_post.message
      end

      test "commission rug report waits for epoch report delay and ignores small increases" do
        rug(1075, before: 5, after: 7)
        CommissionRugReport.new(network: "mainnet").call
        assert_equal 0, XPost.count

        EpochWallClock.update_all(created_at: 30.minutes.ago)
        rug(1075)
        CommissionRugReport.new(network: "mainnet").call
        assert_equal 0, XPost.count
      end

      test "commission rug report fits many validators within post length" do
        20.times do |i|
          validator = create(:validator, :mainnet, name: "Validator with a long name #{i}")
          create(:validator_score_v1, validator: validator, network: "mainnet")
          rug(1075, validator: validator)
        end

        CommissionRugReport.new(network: "mainnet").call

        message = XPost.last.message
        assert message.length <= X_POST_MAX_LENGTH
        assert_match(/and \d+ more\. .* SOL delegated to them\.\z/, message)
      end

      test "repeat offenders lists validators rugging every epoch" do
        (1070..1075).each { |epoch| rug(epoch) }
        occasional = create(:validator, :mainnet, name: "Occasional")
        create(:validator_score_v1, validator: occasional, network: "mainnet")
        rug(1073, validator: occasional)
        rug(1075, validator: occasional)

        RepeatOffenders.new(network: "mainnet").call

        assert_equal "Epoch 1075 repeat commission offenders\n\nBlackMont (every epoch since 1070). 35.7K SOL delegated to them.",
                     XPost.find_by(kind: "repeat_offenders").message
      end

      test "mev commission change reports jito commission increases" do
        @validator.update!(jito_commission: 0)
        @validator.update!(jito_commission: 10_000)
        @validator.update!(jito_commission: 9_900)

        MevCommissionChange.new(network: "mainnet").call

        assert_equal "MEV commission increases in the last 24h: BlackMont 0% → 100%. 35.7K SOL delegated to them.",
                     XPost.find_by(kind: "mev_commission_change").message
      end
    end
  end
end
