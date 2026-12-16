# frozen_string_literal: true

require "test_helper"

class TotalRewardsUpdateServiceTest < ActiveSupport::TestCase
  include SolanaRequestsLogic

  def setup
    @network = "mainnet"
    @solana_url = "https://api.mainnet-beta.solana.com"
    @stake_acc = ["BFpfnLfnE4zY5TNvywbH1sPU9kCe1vo1pPF1QsMHU6gL", "BmZFrXp57Z8b4SDP6sn6pjMwKUzWt6WHT4qg943hGmwa"]

    create(:vote_account, account: "9GJmEHGom9eWo4np4L5vC6b6ri1Df2xN8KFoWixvD1Bs", network: @network)
    create(:vote_account, account: "Gzof6d9Hm9b1g9TqrbqbVBSXAaf1GdxkhKRBmG9Da8y7", network: @network)
  end

  test "#total_rewards_from_stake_accounts returns correct result" do
    cluster_stat = create(:cluster_stat, network: @network)
    epoch = create(:epoch_wall_clock, epoch: 407, network: @network, starting_slot: 1, ending_slot: 2)

    VCR.use_cassette("total_rewards_from_stake_accounts") do
      result = TotalRewardsUpdateService.new(@network, @stake_acc, @solana_url).total_rewards_from_stake_accounts(epoch)

      assert_equal 29627766, result
    end
  end

  test "#total_rewards_from_vote_accounts returns correct result" do
    cluster_stat = create(:cluster_stat, network: @network)
    epoch = create(:epoch_wall_clock, epoch: 407, network: @network, starting_slot: 1, ending_slot: 2)

    VCR.use_cassette("total_rewards_from_vote_accounts") do
      result = TotalRewardsUpdateService.new(@network, @stake_acc, @solana_url).total_rewards_from_vote_accounts(epoch)

      assert_equal 77432940417, result
    end
  end

  test ".from_explorer_stake_accounts returns nil when there are not enough explorer stake accounts" do
    assert_nil TotalRewardsUpdateService.from_explorer_stake_accounts(@network, 100)
  end

  test ".from_explorer_stake_accounts uses accounts active in the rewarded epoch" do
    create(:explorer_stake_account, network: @network, epoch: 100, stake_pubkey: "active", deactivation_epoch: nil)
    create(:explorer_stake_account, network: @network, epoch: 100, stake_pubkey: "deactivating", deactivation_epoch: 100)
    create(:explorer_stake_account, network: @network, epoch: 100, stake_pubkey: "recently_deactivated", deactivation_epoch: 97)
    create(:explorer_stake_account, network: @network, epoch: 100, stake_pubkey: "deactivated", deactivation_epoch: 96)
    create(:explorer_stake_account, network: @network, epoch: 99, stake_pubkey: "closed", deactivation_epoch: nil)
    create(:explorer_stake_account, network: "testnet", epoch: 100, stake_pubkey: "testnet", deactivation_epoch: nil)

    service = TotalRewardsUpdateService.from_explorer_stake_accounts(@network, 100)

    assert_equal %w[active deactivating recently_deactivated].sort, service.instance_variable_get(:@stake_accounts).sort
    assert_equal 99, service.instance_variable_get(:@epoch)
  end

  test "#call updates the given epoch with total rewards" do
    create(:cluster_stat, network: @network, total_active_stake: 1_000)
    rewarded_epoch = create(:epoch_wall_clock, epoch: 99, network: @network)
    create(:epoch_wall_clock, epoch: 100, network: @network)
    create(:epoch_wall_clock, epoch: 101, network: @network)
    requested_epochs = []
    rewards = lambda do |epoch, accounts|
      requested_epochs << epoch
      accounts.map { { "amount" => 10, "postBalance" => 100 } }
    end

    service = TotalRewardsUpdateService.new(@network, @stake_acc, @solana_url, epoch: 99)
    service.stub(:epoch_rewards, rewards) { service.call }

    assert_equal [99], requested_epochs.uniq
    assert_equal 40, rewarded_epoch.reload.total_rewards
    assert_equal 1_000, rewarded_epoch.total_active_stake
  end
  
  test "#total_rewards_from_stake_accounts requests rewards in batches of max 100 accounts" do
    epoch = create(:epoch_wall_clock, epoch: 407, network: @network, starting_slot: 1, ending_slot: 2)
    stake_accounts = (1..250).map { |i| "stake_account_#{i}" }
    service = TotalRewardsUpdateService.new(@network, stake_accounts, @solana_url)
    batch_sizes = []

    epoch_rewards = lambda do |_epoch, accounts|
      batch_sizes << accounts.size
      accounts.map { { "amount" => 1, "postBalance" => 10 } }
    end

    service.stub(:epoch_rewards, epoch_rewards) do
      assert_equal 250, service.total_rewards_from_stake_accounts(epoch)
    end

    assert_equal [100, 100, 50], batch_sizes
  end
end
