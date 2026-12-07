# frozen_string_literal: true

module StakeLogic
  include PipelineLogic
  include SolanaRequestsLogic
  include ApyHelper

  class NoResultsFromSolana < StandardError; end

  REWARDS_BATCH_SIZE = 1000

  def check_current_epoch
    lambda do |p|
      return p unless p.code == 200

      current_epoch = EpochWallClock.by_network(p.payload[:network]).first.epoch
      is_new_epoch = StakePool.where(network: p.payload[:network])
                              .where("processed_epoch IS NULL OR processed_epoch < ?", current_epoch)
                              .exists?
      payload = p.payload.merge(current_epoch: current_epoch, epoch_to_process: current_epoch)

      Pipeline.new(is_new_epoch ? 200 : 300, payload)
    end
  end

  def get_last_batch
    lambda do |p|
      return p unless p.code == 200

      batch = Batch.last_scored(p.payload[:network])

      if batch.nil?
        raise "No batch: #{p.payload[:network]}, #{p.payload[:batch_uuid]}"
      end

      Pipeline.new(200, p.payload.merge(batch: batch))
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from set_this_batch', e)
    end
  end

  def get_stake_accounts
    lambda do |p|
      return p unless p.code == 200

      reduced_stake_accounts = StakePool.where(network: p.payload[:network]).flat_map do |pool|
        pool_stake_acc = cli_request(
          "stakes --withdraw-authority #{pool.authority}",
          p.payload[:config_urls]
        )

        raise NoResultsFromSolana.new('No results from `solana stakes`') if pool_stake_acc.blank?

        pool_stake_acc.select { |sa| sa["withdrawer"] == pool.authority }
      end

      Pipeline.new(200, p.payload.merge(stake_accounts: reduced_stake_accounts))
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from get_stake_accounts', e)
    end
  end

  def get_active_stake_accounts
    lambda do |p|
      return p unless p.code == 200

      stake_accounts = cli_request(
        'stakes',
        p.payload[:config_urls]
      )

      raise NoResultsFromSolana.new('No results from `solana stakes`') if stake_accounts.blank?

      Pipeline.new(200, p.payload.merge(
        stake_accounts_active: stake_accounts_active(p.payload[:network], stake_accounts)
      ))
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from get_active_stake_accounts', e)
    end
  end

  def move_current_stakes_to_history
    lambda do |p|
      return p unless p.code == 200

      old_stakes = StakeAccount.where(network: p.payload[:network]).where.not(epoch: p.payload[:current_epoch])
      saved_epochs = StakeAccountHistory.where(network: p.payload[:network], epoch: old_stakes.distinct.pluck(:epoch))
                                        .distinct
                                        .pluck(:epoch)

      account_histories = old_stakes.where.not(epoch: saved_epochs).map do |old_stake|
        StakeAccountHistory.new(old_stake.attributes.except("id"))
      end

      if account_histories.any?
        StakeAccountHistory.transaction do
          account_histories.each(&:save)
        end
      end

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from move_current_stakes_to_history', e)
    end
  end

  def update_stake_accounts
    lambda do |p|
      return p unless p.code == 200

      network = p.payload[:network]
      vote_accounts = active_vote_accounts_by_address(network, p.payload[:stake_accounts])
      existing_accounts = StakeAccount.where(
        network: network,
        stake_pubkey: p.payload[:stake_accounts].map { |acc| acc['stakePubkey'] }
      ).index_by(&:stake_pubkey)

      StakeAccount.transaction do
        p.payload[:stake_accounts].each do |acc|
          stake_account = existing_accounts[acc['stakePubkey']] ||
                          StakeAccount.new(stake_pubkey: acc['stakePubkey'], network: network)

          stake_account.update(
            account_balance: acc['accountBalance'],
            activation_epoch: acc['activationEpoch'],
            active_stake: acc['activeStake'],
            credits_observed: acc['creditsObserved'],
            deactivating_stake: acc['deactivatingStake'],
            deactivation_epoch: acc['deactivationEpoch'],
            delegated_stake: acc['delegatedStake'],
            delegated_vote_account_address: acc['delegatedVoteAccountAddress'],
            rent_exempt_reserve: acc['rentExemptReserve'],
            stake_type: acc['stakeType'],
            staker: acc['staker'],
            withdrawer: acc['withdrawer'],
            batch_uuid: p.payload[:batch].uuid,
            validator_id: vote_accounts[acc['delegatedVoteAccountAddress']]&.validator_id,
            epoch: p.payload[:current_epoch]
          )
        end
      end

      StakeAccount.where(network: p.payload[:network]).where.not(epoch: p.payload[:current_epoch]).delete_all

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from save_stake_accounts', e)
    end
  end

  def assign_stake_pools
    lambda do |p|
      return p unless p.code == 200

      stake_pools = StakePool.where(network: p.payload[:network])

      stake_pools.each do |pool|
        StakeAccount.where(withdrawer: pool.authority, network: p.payload[:network])
                    .update_all(stake_pool_id: pool.id)
      end

      Pipeline.new(200, p.payload.merge(stake_pools: stake_pools))
    rescue StandardError => e
      Pipeline.new(500, p.payload, 'Error from assign_stake_pools', e)
    end
  end

  def update_stake_pools
    lambda do |p|
      return p unless p.code == 200

      p.payload[:stake_pools].each do |pool|
        StakePools::CalculateAverageStats.new(pool).call
      end

      StakePool.transaction do
        p.payload[:stake_pools].each(&:save)
      end

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from update_stake_pools", e)
    end
  end

  def get_rewards_from_stake_pools
    lambda do |p|
      return p unless p.code == 200

      account_rewards = {}

      StakeAccount.where(network: p.payload[:network]).distinct.pluck(:stake_pubkey).each_slice(REWARDS_BATCH_SIZE) do |batch|
        reward_info = solana_client_request(
          p.payload[:config_urls],
          "get_inflation_reward",
          params: [batch, {}]
        )

        unless reward_info.is_a?(Array) && reward_info.size == batch.size && reward_info.all? { |r| r.nil? || r.is_a?(Hash) }
          raise NoResultsFromSolana.new("No results from `get_inflation_reward`")
        end

        account_rewards.merge!(batch.zip(reward_info).to_h)
      end

      # Sample account_rewards structure:
      # { "account_id"=>{
      #   "amount"=>358573846,
      #   "commission"=>8,
      #   "effectiveSlot"=>169776008,
      #   "epoch"=>392,
      #   "postBalance"=>777282463666
      # }}
      Pipeline.new(200, p.payload.merge!(account_rewards: account_rewards))
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from get_rewards_from_stake_pools", e)
    end
  end

  def assign_epochs
    lambda do |p|
      return p unless p.code == 200
      current_epoch, previous_epoch = set_epochs(p.payload[:network])

      Pipeline.new(200, p.payload.merge!(
        previous_epoch: previous_epoch,
        current_epoch: current_epoch
      ))
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from assign_epochs", e)
    end
  end

  def calculate_apy_for_accounts
    lambda do |p|
      return p unless p.code == 200

      num_of_epochs = number_of_epochs_in_year(p.payload[:network])

      StakeAccount.where(network: p.payload[:network]).each do |acc|
        apy = nil
        if p.payload[:account_rewards][acc.stake_pubkey]
          rewards = p.payload[:account_rewards][acc.stake_pubkey].symbolize_keys
          credits_diff = reward_with_fee(acc.stake_pool&.manager_fee, rewards[:amount])
          apy = calculate_apy(credits_diff, rewards, num_of_epochs)
        end
        acc.update(apy: apy)
      end

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from calculate_apy_for_accounts", e)
    end
  end

  def calculate_apy_for_pools
    lambda do |p|
      return p unless p.code == 200
      p.payload[:stake_pools].each do |pool|

        # select single history for each pubkey from the previous epoch
        history_accounts = StakeAccountHistory.select(
          "DISTINCT(stake_pubkey) stake_pubkey, active_stake"
        ).where(
          stake_pool: pool,
          epoch: p.payload[:previous_epoch].epoch
        )

        # total stake of all accounts in the pool
        total_stake = 0

        # sum of apy * stake
        weighted_apy_sum = pool.stake_accounts.inject(0) do |sum, sa|
          stake = history_accounts.select{ |h| h&.stake_pubkey == sa.stake_pubkey }.first&.active_stake
          # we don't want to include accounts with no stake
          if stake && stake > 0
            total_stake += stake
            if sa.apy
              sum = sum + sa.apy * stake
            end
          end
          sum
        end

        if total_stake > 0
          average_apy = weighted_apy_sum / total_stake.to_f
          pool.update(average_apy: average_apy)
        end
      end

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from calculate_apy_for_pools", e)
    end
  end

  def mark_stake_pools_processed
    lambda do |p|
      return p unless p.code == 200

      StakePool.where(network: p.payload[:network]).update_all(processed_epoch: p.payload[:epoch_to_process])

      Pipeline.new(200, p.payload)
    rescue StandardError => e
      Pipeline.new(500, p.payload, "Error from mark_stake_pools_processed", e)
    end
  end

  private

  def active_vote_accounts_by_address(network, stake_accounts)
    VoteAccount.joins(:validator)
               .where(
                 network: network,
                 account: stake_accounts.map { |acc| acc['delegatedVoteAccountAddress'] }.compact.uniq,
                 validators: { is_active: true }
               )
               .order(id: :asc)
               .index_by(&:account)
  end

  def recent_epochs(network)
    @recent_epochs ||= EpochWallClock.recent_finished(network).pluck(:epoch)
  end

  def stake_accounts_active(network, stake_accounts)
    active_stake_accounts = stake_accounts.select do |account|
      account["deactivationEpoch"].nil? ||
        recent_epochs(network).include?(account["deactivationEpoch"])
    end

    active_stake_accounts.map { |account| account["stakePubkey"] }
  end
end
