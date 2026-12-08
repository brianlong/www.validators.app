# frozen_string_literal: true

require File.expand_path('../config/environment', __dir__)

File.open(Rails.root.join("tmp", "x_notifications.lock"), File::RDWR | File::CREAT) do |lock|
  exit unless lock.flock(File::LOCK_EX | File::LOCK_NB)

  X_NOTIFICATIONS_NETWORKS.each do |network|
    XNotifications::DetectService.new(network: network).call
  end

  x_post = XNotifications::PublishNextService.new.call
  puts x_post ? "#{x_post.status} #{x_post.kind}: #{x_post.message}" : "nothing to publish"
end
