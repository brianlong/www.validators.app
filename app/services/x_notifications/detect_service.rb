# frozen_string_literal: true

module XNotifications
  class DetectService
    def initialize(network:, config: X_NOTIFICATIONS, logger: XNotifications.logger)
      @network = network
      @config = config
      @logger = logger
    end

    def call
      return unless @network.in?(X_NOTIFICATIONS_NETWORKS)

      Registry.enabled_kinds(@config).each do |kind|
        Registry.detector_for(kind).new(network: @network).call
      rescue StandardError => e
        @logger.error("[detect] #{kind} #{@network}: #{e.class} #{e.message}")
        Appsignal.send_error(e) if Rails.env.in?(%w[stage production])
      end
    end
  end
end
