# == Schema Information
#
# Table name: asn_stats
#
#  id                              :bigint           not null, primary key
#  active_stake                    :float(24)
#  average_score                   :float(24)
#  calculated_at                   :datetime
#  data_centers                    :text(65535)
#  network                         :string(191)
#  population                      :integer
#  traits_autonomous_system_number :integer
#  created_at                      :datetime         not null
#  updated_at                      :datetime         not null
#
# Indexes
#
#  index_asn_stats_on_network  (network)
#
class AsnStat < ApplicationRecord
  serialize :data_centers, coder: JSON
end
