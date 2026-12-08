# frozen_string_literal: true

module XNotifications
  module Detectors
    class ClusterHalt < Base
      def call
        samples = ClusterSamples.new(network: @network, since: lookback_start).call
        return if samples.size < 2

        enqueue_halts(samples)
        enqueue_slowdown(samples)
      end

      private

      def enqueue_halts(samples)
        stalled_since = nil

        samples.each_cons(2) do |previous, current|
          if current.root_block <= previous.root_block
            stalled_since ||= previous.created_at
            next
          end

          enqueue_halt(stalled_since, current.created_at) if stalled_since
          stalled_since = nil
        end

        enqueue_halt(stalled_since, nil) if stalled_since
      end

      def enqueue_halt(started_at, ended_at)
        duration = (ended_at || Time.current) - started_at
        return if duration < X_CLUSTER_HALT_MIN_MINUTES.minutes

        status = ended_at ? "between #{format_time(started_at)} and #{format_time(ended_at)}" : "since #{format_time(started_at)}"

        enqueue(
          reference_key: "cluster_halt:#{@network}:#{started_at.to_i}",
          metadata: { "started_at" => started_at.iso8601, "ended_at" => ended_at&.iso8601 },
          message: "Possible #{@network} halt: no new roots #{status} (#{format_duration(duration)})."
        )
      end

      def enqueue_slowdown(samples)
        rates = samples.each_cons(2).filter_map do |previous, current|
          seconds = current.created_at - previous.created_at
          next unless seconds.positive? && current.root_block > previous.root_block

          [(current.root_block - previous.root_block) / seconds, previous.created_at]
        end
        return if rates.empty?

        average_rate = rates.sum(&:first) / rates.size
        return if average_rate >= X_CLUSTER_MIN_SLOTS_PER_SECOND

        enqueue(
          reference_key: "cluster_halt:#{@network}:slowdown:#{Date.current}",
          metadata: { "slots_per_second" => average_rate.round(2) },
          message: "#{@network.capitalize} slowdown: roots advanced at #{average_rate.round(2)} slots/s " \
                   "over the last #{X_DETECTION_LOOKBACK_HOURS}h (expected ~2.5)."
        )
      end

      def format_time(time)
        time.utc.strftime("%Y-%m-%d %H:%M UTC")
      end
    end
  end
end
