# frozen_string_literal: true

X_NOTIFICATIONS = {
  large_validator_outage: { enabled: false, priority: 5 },
  delinquency_started: { enabled: true, priority: 10 },
  delinquency_resolved: { enabled: true, priority: 11 },
  cluster_halt: { enabled: false, priority: 1 },
  delinquent_stake_spike: { enabled: false, priority: 2 },
  commission_rug_report: { enabled: false, priority: 20 },
  repeat_offenders: { enabled: false, priority: 21 },
  mev_commission_change: { enabled: false, priority: 22 },
  upcoming_fee_change: { enabled: false, priority: 30 },
  pool_fee_change: { enabled: false, priority: 31 },
  pool_exposure: { enabled: false, priority: 32 },
  pool_apy_drop: { enabled: false, priority: 33 },
  stake_allocation_report: { enabled: false, priority: 34 },
  software_version_adoption: { enabled: false, priority: 40 },
  epoch_summary: { enabled: false, priority: 50 }
}.freeze

X_NOTIFICATIONS_NETWORKS = %w[mainnet].freeze
X_NOTIFICATIONS_LIVE_ENVIRONMENTS = %w[production].freeze

X_POST_MAX_LENGTH = 280
X_POST_MAX_ATTEMPTS = 3
X_QUEUE_TTL_HOURS = 72
X_DETECTION_LOOKBACK_HOURS = 24

X_DELINQUENCY_MIN_MINUTES = 15
X_DELINQUENCY_MAX_AGE_HOURS = 48
X_DELINQUENCY_MIN_STAKE_SOL = 100_000
X_DELINQUENCY_SUMMARY_MIN_EVENTS = 2
X_LARGE_OUTAGE_MIN_STAKE_SOL = 1_000_000

X_COMMISSION_MIN_INCREASE = 10
X_REPEAT_OFFENDER_MIN_EPOCHS = 3
X_MEV_COMMISSION_MIN_CHANGE_BPS = 500

X_STAKE_POOL_MIN_CHANGE_SOL = 10_000
X_POOL_EXPOSURE_MIN_STAKE_SOL = 10_000
X_POOL_APY_MIN_DROP = 0.5

X_CLUSTER_HALT_MIN_MINUTES = 10
X_CLUSTER_MIN_SLOTS_PER_SECOND = 1.5
X_CLUSTER_SAMPLE_BATCHES = 200
X_DELINQUENT_STAKE_SPIKE_PERCENT = 5

X_SOFTWARE_VERSION_MILESTONES = [33, 66].freeze
X_SOFTWARE_VERSION_MIN_CLIENT_SHARE = 10

X_EPOCH_REPORT_DELAY_HOURS = 2
