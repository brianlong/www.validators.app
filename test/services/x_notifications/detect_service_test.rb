# frozen_string_literal: true

require "test_helper"

module XNotifications
  class DetectServiceTest < ActiveSupport::TestCase
    test "every configured kind has a detector" do
      X_NOTIFICATIONS.each_key do |kind|
        assert Registry.detector_for(kind) < Detectors::Base, "missing detector for #{kind}"
      end
    end

    test "runs only enabled detectors in priority order" do
      called = []
      config = {
        delinquency_resolved: { enabled: true, priority: 11 },
        delinquency_started: { enabled: true, priority: 10 },
        epoch_summary: { enabled: false, priority: 50 }
      }
      fake_detector = lambda do |kind|
        Class.new { define_method(:initialize) { |network:| nil }; define_method(:call) { called << kind } }
      end

      Registry.stub(:detector_for, fake_detector) do
        DetectService.new(network: "mainnet", config: config).call
      end

      assert_equal %i[delinquency_started delinquency_resolved], called
    end

    test "continues with other detectors when one fails" do
      called = []
      config = {
        delinquency_started: { enabled: true, priority: 10 },
        delinquency_resolved: { enabled: true, priority: 11 }
      }
      fake_detector = lambda do |kind|
        Class.new do
          define_method(:initialize) { |network:| nil }
          define_method(:call) { kind == :delinquency_started ? raise("boom") : called << kind }
        end
      end

      Registry.stub(:detector_for, fake_detector) do
        DetectService.new(network: "mainnet", config: config, logger: Logger.new(nil)).call
      end

      assert_equal %i[delinquency_resolved], called
    end

    test "does nothing for networks without notifications" do
      Registry.stub(:detector_for, ->(_kind) { raise "should not be called" }) do
        DetectService.new(network: "testnet").call
      end
    end
  end
end
