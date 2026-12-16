# frozen_string_literal: true

class AddProcessedEpochToStakePools < ActiveRecord::Migration[6.1]
  def change
    add_column :stake_pools, :processed_epoch, :integer
  end
end
