# frozen_string_literal: true

require "test_helper"

class GatherExplorerStakeAccountsServiceTest < ActiveSupport::TestCase
  setup do
    @testnet_url = 'https://api.testnet.solana.com'
    @mainnet_url = 'https://api.mainnet-beta.solana.com'
    @json_data = file_fixture("stake_accounts.json").read
    @network = "mainnet"
    @epoch_wall_clock = create(:epoch_wall_clock, network: @network, epoch: 333)
  end

  test "gather_explorer_stake_accounts saves correct records" do
    SolanaCliService.stub(:request, @json_data, ['stakes', @mainnet_url]) do
      GatherExplorerStakeAccountsService.new(
        network: @network,
        config_urls: [@mainnet_url],
        demo: false,
        current_epoch: 123
      ).call

      assert_equal 10, ExplorerStakeAccount.count
      assert_equal [123], ExplorerStakeAccount.all.map(&:epoch).uniq
    end
  end

  test "gather_explorer_stake_accounts updates existing records without duplicates and audits changes" do
    existing = create(
      :explorer_stake_account,
      network: @network,
      stake_pubkey: "J5f4mNtAtVYvrKD3RtbFu2WzHxXJ3szXUbeWJvPavrQE",
      account_balance: 1,
      epoch: 122
    )
    audits_count = existing.audits.count

    SolanaCliService.stub(:request, @json_data, ['stakes', @mainnet_url]) do
      2.times do
        GatherExplorerStakeAccountsService.new(
          network: @network,
          config_urls: [@mainnet_url],
          demo: false,
          current_epoch: 123
        ).call
      end
    end

    existing.reload
    assert_equal 10, ExplorerStakeAccount.count
    assert_equal 123, existing.epoch
    assert_equal 1_578_845_545_052, existing.account_balance
    assert_equal audits_count + 1, existing.audits.count
    assert_equal [1, 1_578_845_545_052], existing.audits.last.audited_changes["account_balance"]
  end

  test "gather_explorer_stake_accounts does not save records in demo mode" do
    SolanaCliService.stub(:request, @json_data, ['stakes', @mainnet_url]) do
      GatherExplorerStakeAccountsService.new(
        network: @network,
        config_urls: [@mainnet_url],
        demo: true,
        current_epoch: 123
      ).call

      refute ExplorerStakeAccount.any?
    end
  end

  test "gather_explorer_stake_accounts gets correct current_epoch if given nil" do
    SolanaCliService.stub(:request, @json_data, ['stakes', @mainnet_url]) do
      GatherExplorerStakeAccountsService.new(
        network: @network,
        config_urls: [@mainnet_url],
        demo: false
      ).call

      assert_equal 333, ExplorerStakeAccount.last.epoch
    end
  end
end
