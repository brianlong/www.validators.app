# frozen_string_literal: true

require "test_helper"

module XNotifications
  module Detectors
    class DelinquencyDetectorsTest < ActiveSupport::TestCase
      LAMPORTS = 1_000_000_000

      setup do
        @validator = create(:validator, :mainnet, name: "Gotas")
        @score = create(:validator_score_v1, validator: @validator, network: "mainnet", active_stake: 139_700 * LAMPORTS)
      end

      def history(delinquent, created_at)
        create(
          :validator_history,
          validator: @validator,
          account: @validator.account,
          network: "mainnet",
          delinquent: delinquent,
          active_stake: 139_700 * LAMPORTS,
          created_at: created_at
        )
      end

      test "started enqueues incident longer than min minutes with metadata" do
        history(false, 40.minutes.ago)
        history(true, 30.minutes.ago)
        history(true, 10.minutes.ago)

        DelinquencyStarted.new(network: "mainnet").call

        x_post = XPost.find_by(kind: "delinquency_started")
        assert_equal "queued", x_post.status
        assert_equal @validator, x_post.validator
        assert_nil x_post.metadata["ended_at"]
        assert_equal "Gotas has stopped voting. Delinquent for 30 minutes with 139.7K SOL delegated.",
                     DelinquencyStarted.new(network: "mainnet").render(x_post)
      end

      test "started ignores short incidents and small validators" do
        history(false, 40.minutes.ago)
        history(true, 30.minutes.ago)
        history(false, 25.minutes.ago)
        small = create(:validator, :mainnet)
        create(:validator_score_v1, validator: small, network: "mainnet", active_stake: 10 * LAMPORTS)
        create(:validator_history, validator: small, account: small.account, network: "mainnet", delinquent: true, created_at: 1.hour.ago)

        DelinquencyStarted.new(network: "mainnet").call

        assert_equal 0, XPost.count
      end

      test "started uses delinquency start from before lookback window" do
        history(false, 30.hours.ago)
        history(true, 29.hours.ago)
        history(true, 1.hour.ago)

        DelinquencyStarted.new(network: "mainnet").call

        assert_in_delta 29.hours.ago.to_i, Time.zone.parse(XPost.last.metadata["started_at"]).to_i, 2
      end

      test "started skips incidents older than max age" do
        history(false, 60.hours.ago)
        history(true, 59.hours.ago)
        history(true, 1.hour.ago)

        DelinquencyStarted.new(network: "mainnet").call

        assert_equal 0, XPost.count
      end

      test "resolved enqueues finished incident linked to started post" do
        history(false, 90.minutes.ago)
        history(true, 80.minutes.ago)
        history(false, 8.minutes.ago)

        DelinquencyStarted.new(network: "mainnet").call
        DelinquencyResolved.new(network: "mainnet").call
        DelinquencyResolved.new(network: "mainnet").call

        started = XPost.find_by(kind: "delinquency_started")
        resolved = XPost.where(kind: "delinquency_resolved")
        assert_equal 1, resolved.count
        assert_equal started, resolved.first.parent
        assert_equal "Gotas is voting again after 1h 12m.", DelinquencyResolved.new(network: "mainnet").render(resolved.first)
        assert_equal "Gotas stopped voting for 1h 12m with 139.7K SOL delegated.",
                     DelinquencyStarted.new(network: "mainnet").render(started)
      end

      test "large validator outage uses higher stake threshold" do
        history(false, 40.minutes.ago)
        history(true, 30.minutes.ago)

        LargeValidatorOutage.new(network: "mainnet").call
        assert_equal 0, XPost.count

        @score.update!(active_stake: 2_000_000 * LAMPORTS)
        LargeValidatorOutage.new(network: "mainnet").call

        x_post = XPost.find_by(kind: "large_validator_outage")
        assert_match(/\ALarge validator outage: Gotas with 139.7K SOL delegated has been delinquent for 30 minutes\.\z/,
                     LargeValidatorOutage.new(network: "mainnet").render(x_post))
      end
    end
  end
end
