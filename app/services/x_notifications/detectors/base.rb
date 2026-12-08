# frozen_string_literal: true

module XNotifications
  module Detectors
    class Base
      include Formatting

      UNPUBLISHABLE_PARENT_STATUSES = %w[failed skipped expired].freeze

      def self.kind
        name.demodulize.underscore
      end

      def initialize(network:)
        @network = network
      end

      def call
        raise NotImplementedError
      end

      def render(x_post)
        x_post.message
      end

      def stale?(_x_post)
        false
      end

      private

      def enqueue(reference_key:, message: nil, metadata: {}, validator: nil, parent: nil)
        return if XPost.exists?(reference_key: reference_key)

        XPost.create!(
          kind: self.class.kind,
          network: @network,
          reference_key: reference_key,
          message: message,
          metadata: metadata,
          validator: validator,
          parent: parent,
          status: "queued"
        )
      rescue ActiveRecord::RecordNotUnique
        nil
      end

      def lookback_start
        X_DETECTION_LOOKBACK_HOURS.hours.ago
      end

      def lamports(sol)
        sol * LAMPORTS_PER_SOL
      end

      def current_epoch
        @current_epoch ||= EpochWallClock.by_network(@network).first
      end

      def report_epoch
        return unless current_epoch
        return if current_epoch.created_at > X_EPOCH_REPORT_DELAY_HOURS.hours.ago

        current_epoch.epoch - 1
      end

      def update_audits(auditable_class, attributes)
        Audited::Audit.where(
          auditable_type: auditable_class.name,
          auditable_id: auditable_class.where(network: @network).select(:id),
          action: "update"
        ).where("created_at >= ?", lookback_start)
                      .order(:created_at)
                      .select { |audit| (audit.audited_changes.keys & attributes.map(&:to_s)).any? }
      end
    end
  end
end
