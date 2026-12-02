# frozen_string_literal: true

require "test_helper"

class CreateVoteAccountStakeHistoryServiceTest < ActiveSupport::TestCase
  setup do
    @network = "testnet"
    @epoch = 1
    @vash_service = CreateVoteAccountStakeHistoryService.new(network: @network, epoch: @epoch)
    @vote_account = create(:vote_account, network: @network, is_active: true)
    @stake_account = create(
      :explorer_stake_account,
      network: @network,
      delegated_vote_account_address: @vote_account.account,
      epoch: @epoch
    )
  end

  test "call creates vote account stake history" do
    @vash_service.call
    vash = VoteAccountStakeHistory.find_by(epoch: @epoch, vote_account: @vote_account, network: @network)

    assert_equal @stake_account.account_balance, vash.account_balance
    assert_equal @stake_account.active_stake, vash.active_stake
    assert_nil vash.credits_observed
    assert_equal @stake_account.deactivating_stake, vash.deactivating_stake
    assert_equal @stake_account.delegated_stake, vash.delegated_stake
    assert_equal @stake_account.rent_exempt_reserve, vash.rent_exempt_reserve
    assert_equal 1, vash.delegating_stake_accounts_count
  end

  test "call creates explorer stake account history stat" do
    @vash_service.call
    esah = ExplorerStakeAccountHistoryStat.find_by(epoch: @epoch, network: @network)

    assert_equal @stake_account.account_balance, esah.account_balance
    assert_equal @stake_account.active_stake, esah.active_stake
    assert_nil esah.credits_observed
    assert_equal @stake_account.deactivating_stake, esah.deactivating_stake
    assert_equal @stake_account.delegated_stake, esah.delegated_stake
    assert_equal @stake_account.rent_exempt_reserve, esah.rent_exempt_reserve
    assert_equal 1, esah.delegating_stake_accounts_count
  end

  test "call updates existing explorer stake account history stat for the same epoch" do
    @vash_service.call
    create(
      :explorer_stake_account,
      network: @network,
      stake_pubkey: "second_stake_pubkey",
      delegated_vote_account_address: @vote_account.account,
      epoch: @epoch
    )

    CreateVoteAccountStakeHistoryService.new(network: @network, epoch: @epoch).call

    assert_equal 1, ExplorerStakeAccountHistoryStat.where(epoch: @epoch, network: @network).count
    assert_equal 2, ExplorerStakeAccountHistoryStat.find_by(epoch: @epoch, network: @network).delegating_stake_accounts_count
  end

  test "call excludes fully deactivated accounts from delegated stake" do
    create(
      :explorer_stake_account,
      network: @network,
      stake_pubkey: "deactivated_stake_pubkey",
      delegated_vote_account_address: @vote_account.account,
      epoch: @epoch,
      active_stake: nil,
      deactivating_stake: nil,
      deactivation_epoch: @epoch - 1,
      delegated_stake: 10_000
    )
    create(
      :explorer_stake_account,
      network: @network,
      stake_pubkey: "deactivating_stake_pubkey",
      delegated_vote_account_address: @vote_account.account,
      epoch: @epoch,
      active_stake: 300,
      deactivation_epoch: @epoch,
      delegated_stake: 300
    )
    create(
      :explorer_stake_account,
      network: @network,
      stake_pubkey: "activating_stake_pubkey",
      delegated_vote_account_address: @vote_account.account,
      epoch: @epoch,
      active_stake: nil,
      deactivation_epoch: nil,
      delegated_stake: 200
    )

    @vash_service.call
    vash = VoteAccountStakeHistory.find_by(epoch: @epoch, vote_account: @vote_account, network: @network)
    esah = ExplorerStakeAccountHistoryStat.find_by(epoch: @epoch, network: @network)
    expected = @stake_account.delegated_stake + 300 + 200

    assert_equal expected, vash.delegated_stake
    assert_equal expected, esah.delegated_stake
    assert_equal 4, esah.delegating_stake_accounts_count
  end

  test "call does not raise and keeps vote account stake history when stat cannot be saved" do
    ExplorerStakeAccountHistoryStat.stub(:find_or_initialize_by, ->(*) { raise ActiveModel::RangeError, "out of range" }) do
      assert_nothing_raised { @vash_service.call }
    end

    assert VoteAccountStakeHistory.exists?(epoch: @epoch, vote_account: @vote_account, network: @network)
    assert_nil ExplorerStakeAccountHistoryStat.find_by(epoch: @epoch, network: @network)
  end
end
