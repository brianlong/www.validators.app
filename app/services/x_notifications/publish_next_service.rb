# frozen_string_literal: true

module XNotifications
  class PublishNextService
    DELINQUENCY_KINDS = %w[delinquency_started delinquency_resolved].freeze

    def initialize(client: XClient.new, config: X_NOTIFICATIONS, logger: XNotifications.logger)
      @client = client
      @config = config
      @logger = logger
    end

    def call
      expire_old_posts

      queued_posts.each do |x_post|
        detector = Registry.detector_for(x_post.kind).new(network: x_post.network)

        if detector.stale?(x_post)
          x_post.update!(status: "skipped")
          next
        end

        return publish_delinquency_summary(x_post) if delinquency_summary?(x_post)

        deliver(x_post, detector.render(x_post), in_reply_to: x_post.parent&.x_post_id)
        return x_post
      end

      nil
    end

    private

    def queued_posts
      XPost.queued
           .where(kind: enabled_kinds, network: X_NOTIFICATIONS_NETWORKS)
           .includes(:validator, :parent)
           .sort_by { |x_post| [Registry.priority(x_post.kind, @config), x_post.created_at, x_post.id] }
    end

    def enabled_kinds
      Registry.enabled_kinds(@config).map(&:to_s)
    end

    def expire_old_posts
      XPost.queued.where("created_at < ?", X_QUEUE_TTL_HOURS.hours.ago).update_all(status: "expired", updated_at: Time.current)
    end

    def delinquency_events(network)
      XPost.queued
           .where(network: network, kind: DELINQUENCY_KINDS & enabled_kinds)
           .includes(:validator, :parent)
           .order(:created_at)
    end

    def delinquency_summary?(x_post)
      x_post.kind.in?(DELINQUENCY_KINDS) &&
        delinquency_events(x_post.network).count >= X_DELINQUENCY_SUMMARY_MIN_EVENTS
    end

    def publish_delinquency_summary(x_post)
      events = delinquency_events(x_post.network).to_a
      summary = XPost.create!(
        kind: "delinquency_summary",
        network: x_post.network,
        reference_key: "delinquency_summary:#{x_post.network}:#{events.map(&:id).join('-')}",
        metadata: { "x_post_ids" => events.map(&:id) },
        status: "queued"
      )

      if deliver(summary, DelinquencySummary.new(events).message, retry_failures: false)
        events.each do |event|
          event.update!(status: "aggregated", parent: summary, x_post_id: summary.x_post_id, posted_at: summary.posted_at)
        end
      else
        events.each { |event| register_failure(event, summary.error) }
      end

      summary
    end

    def deliver(x_post, message, in_reply_to: nil, retry_failures: true)
      x_post.update!(message: message.truncate(X_POST_MAX_LENGTH, omission: "…"))

      unless live?
        @logger.info("[dry_run] #{x_post.kind}: #{x_post.message}")
        x_post.update!(status: "dry_run", posted_at: Time.current)
        return true
      end

      x_post_id = @client.create_post(text: x_post.message, in_reply_to: in_reply_to)
      x_post.update!(status: "posted", x_post_id: x_post_id, posted_at: Time.current)
      true
    rescue StandardError => e
      @logger.error("[failed] #{x_post.kind}: #{e.class} #{e.message}")
      Appsignal.send_error(e) if Rails.env.in?(%w[stage production])
      retry_failures ? register_failure(x_post, e.message) : x_post.update!(status: "failed", error: e.message)
      false
    end

    def register_failure(x_post, error)
      attempts = x_post.attempts + 1
      x_post.update!(
        attempts: attempts,
        error: error,
        status: attempts >= X_POST_MAX_ATTEMPTS ? "failed" : "queued"
      )
    end

    def live?
      @client.configured? && Rails.env.in?(X_NOTIFICATIONS_LIVE_ENVIRONMENTS)
    end
  end
end
