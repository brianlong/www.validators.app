# frozen_string_literal: true

require "test_helper"

module XNotifications
  class PublishNextServiceTest < ActiveSupport::TestCase
    CONFIG = {
      delinquency_started: { enabled: true, priority: 10 },
      delinquency_resolved: { enabled: true, priority: 11 },
      commission_rug_report: { enabled: true, priority: 20 },
      epoch_summary: { enabled: false, priority: 50 }
    }.freeze

    setup do
      @client = FakeXClient.new
      @validator = create(:validator, :mainnet, name: "Gotas")
      create(:validator_score_v1, validator: @validator, network: "mainnet")
    end

    def queue(kind, reference_key, message: "#{kind} message", **attributes)
      XPost.create!(
        { kind: kind, network: "mainnet", reference_key: reference_key, message: message, status: "queued", metadata: {} }.merge(attributes)
      )
    end

    def delinquency_event(kind, started_at:, ended_at: nil, parent: nil)
      queue(
        kind,
        "#{kind}:#{@validator.id}:#{started_at.to_i}",
        message: nil,
        validator: @validator,
        parent: parent,
        metadata: { "started_at" => started_at.iso8601, "ended_at" => ended_at&.iso8601, "active_stake" => 139_700 * 1_000_000_000 }
      )
    end

    def publish(client: @client)
      PublishNextService.new(client: client, config: CONFIG).call
    end

    def live
      Rails.env.stub(:in?, true) { yield }
    end

    test "publishes only one post per call ordered by priority" do
      queue("commission_rug_report", "report")
      delinquency_event("delinquency_started", started_at: 20.minutes.ago)

      x_post = publish

      assert_equal "delinquency_started", x_post.kind
      assert_equal "dry_run", x_post.status
      assert_equal 1, XPost.queued.count
    end

    test "returns nil when nothing is queued" do
      assert_nil publish
    end

    test "ignores disabled kinds" do
      queue("epoch_summary", "summary")

      assert_nil publish
      assert_equal "queued", XPost.find_by(reference_key: "summary").status
    end

    test "expires posts older than queue ttl" do
      old = queue("commission_rug_report", "old", created_at: (X_QUEUE_TTL_HOURS + 1).hours.ago)

      assert_nil publish
      assert_equal "expired", old.reload.status
    end

    test "publishes in live mode and replies to parent post" do
      started = queue("delinquency_started", "started", status: "posted", x_post_id: "123")
      delinquency_event("delinquency_resolved", started_at: 80.minutes.ago, ended_at: 8.minutes.ago, parent: started)

      live do
        x_post = publish

        assert_equal "posted", x_post.status
        assert_equal "x-1", x_post.x_post_id
        assert_equal [{ text: "Gotas is voting again after 1h 12m.", in_reply_to: "123" }], @client.posts
      end
    end

    test "skips stale resolved post when started post failed" do
      started = queue("delinquency_started", "started", status: "failed")
      resolved = delinquency_event("delinquency_resolved", started_at: 80.minutes.ago, ended_at: 8.minutes.ago, parent: started)
      queue("commission_rug_report", "report")

      x_post = publish

      assert_equal "skipped", resolved.reload.status
      assert_equal "commission_rug_report", x_post.kind
    end

    test "aggregates delinquency events into one summary post" do
      started = delinquency_event("delinquency_started", started_at: 80.minutes.ago, ended_at: 8.minutes.ago)
      resolved = delinquency_event("delinquency_resolved", started_at: 80.minutes.ago, ended_at: 8.minutes.ago, parent: started)
      other = create(:validator, :mainnet, name: "Solayer")
      create(:validator_score_v1, validator: other, network: "mainnet")
      ongoing = queue(
        "delinquency_started",
        "other",
        message: nil,
        validator: other,
        metadata: { "started_at" => 30.minutes.ago.iso8601, "ended_at" => nil, "active_stake" => 350_000 * 1_000_000_000 }
      )

      live do
        summary = publish

        assert_equal "delinquency_summary", summary.kind
        assert_equal "posted", summary.status
        assert_equal 1, @client.posts.size
        expected = "Validator delinquency report\n\n2 validators with 489.7K SOL delegated stopped voting:\n" \
                   "• Solayer: still delinquent (30 minutes), 350.0K SOL\n" \
                   "• Gotas: 1h 12m, 139.7K SOL"
        assert_equal expected, summary.message
        [started, resolved, ongoing].each do |event|
          event.reload
          assert_equal "aggregated", event.status
          assert_equal summary, event.parent
          assert_equal summary.x_post_id, event.x_post_id
        end
      end
    end

    test "keeps post queued after failure until max attempts" do
      queue("commission_rug_report", "report")
      client = FakeXClient.new(error: XClient::XResponseError.new("402: CreditsDepleted"))

      live do
        X_POST_MAX_ATTEMPTS.times { publish(client: client) }
      end

      x_post = XPost.find_by(reference_key: "report")
      assert_equal "failed", x_post.status
      assert_equal X_POST_MAX_ATTEMPTS, x_post.attempts
      assert_equal "402: CreditsDepleted", x_post.error
    end

    test "marks summary failed and counts attempt on aggregated events" do
      started = delinquency_event("delinquency_started", started_at: 80.minutes.ago, ended_at: 8.minutes.ago)
      delinquency_event("delinquency_resolved", started_at: 80.minutes.ago, ended_at: 8.minutes.ago, parent: started)
      client = FakeXClient.new(error: XClient::XResponseError.new("503"))

      summary = live { publish(client: client) }

      assert_equal "failed", summary.status
      assert_equal [1], XPost.queued.distinct.pluck(:attempts)
    end
  end
end
