# frozen_string_literal: true

FactoryBot.define do
  factory :explorer_stake_account_history_stat do
    network { "testnet" }
    epoch { 123 }
    account_balance { 1234 }
    active_stake { 567 }
    average_active_stake { 567 }
    deactivating_stake { 1112 }
    delegated_stake { 1516 }
    rent_exempt_reserve { 1718 }
    delegating_stake_accounts_count { 1 }
  end
end
