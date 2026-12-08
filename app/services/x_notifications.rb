# frozen_string_literal: true

module XNotifications
  def self.logger
    log_path = File.join(Rails.root, "log", Rails.env)
    FileUtils.mkdir_p(log_path)

    @logger ||= Logger.new(File.join(log_path, "x_notifications.log"))
  end
end
