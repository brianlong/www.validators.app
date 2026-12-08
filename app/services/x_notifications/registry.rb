# frozen_string_literal: true

module XNotifications
  module Registry
    module_function

    def detector_for(kind)
      "XNotifications::Detectors::#{kind.to_s.camelize}".constantize
    end

    def enabled_kinds(config = X_NOTIFICATIONS)
      config.select { |_kind, options| options[:enabled] }.keys.sort_by { |kind| priority(kind, config) }
    end

    def priority(kind, config = X_NOTIFICATIONS)
      config.dig(kind.to_sym, :priority) || Float::INFINITY
    end
  end
end
