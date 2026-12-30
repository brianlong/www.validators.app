# frozen_string_literal: true

require 'test_helper'

# SolanaLogicTest
class SolanaLogicTest < ActiveSupport::TestCase
  include SolanaLogic

  def setup
    @testnet_url = 'https://api.testnet.solana.com'
    @mainnet_url = 'https://api.mainnet-beta.solana.com'

    @local_url = 'http://127.0.0.1:8899'
    # Create our initial payload with the input values
    @testnet_initial_payload = {
      # config_urls: Rails.application.credentials.solana[:testnet_urls],
      config_urls: [
        @testnet_url,
        @local_url
      ],
      network: 'testnet'
    }

    @mainnet_initial_payload = {
      # config_urls: Rails.application.credentials.solana[:testnet_urls],
      config_urls: [
        @mainnet_url
      ],
      network: 'mainnet'
    }

    validators_info
  end

  def validators_info
    validators_info = file_fixture('validators_info.json')
    @validators_info ||= JSON.parse(validators_info.read)
  end

  test 'array_average' do
    assert_equal 2, array_average([1,2,3])
    assert_nil array_average('TEST')
    assert_nil array_average(nil)
    assert_nil array_average([])
    assert_equal 0, array_average(['A','B','C'])
    assert_equal 1, array_average([1])
    assert_equal 2, array_average([1, nil, 3])
  end

  test 'batch_set' do
    p = Pipeline.new(200, @testnet_initial_payload)
                .then(&batch_set)
    assert_not_nil p[:payload][:batch_uuid]
    assert p[:payload][:batch_uuid].include?('-')
  end

  test 'batch_touch' do
    # Create a new batch record
    p = Pipeline.new(200, @testnet_initial_payload)
                .then(&batch_set)

    batch = Batch.where(uuid: p[:payload][:batch_uuid]).first

    list = create_list(
      :validator_block_history, 3,
      batch_uuid: p[:payload][:batch_uuid],
      network: p[:payload][:network]
    )
    list.each do |el|
      # to skip callback
      el.update_column(:skipped_slot_percent_moving_average, 5)
    end

    assert_not_nil p[:payload][:batch_uuid]
    assert p[:payload][:batch_uuid].include?('-')

    # Show that the created_at * updated_at columns are equal.
    assert_equal batch.created_at, batch.updated_at

    # Sleep for a bit
    sleep(2)

    # Touch the batch record
    _p = Pipeline.new(200, @testnet_initial_payload .merge(batch_uuid: batch.uuid))
                 .then(&batch_touch)

    # Show that the created_at & updated_at columns are now different
    batch.reload
    assert_not_equal batch.created_at, batch.updated_at
    assert_equal batch.skipped_slot_all_average, 5
  end

  test 'batch_touch does not mark batch as gathered after failed step' do
    p = Pipeline.new(200, @testnet_initial_payload)
                .then(&batch_set)
    batch = Batch.where(uuid: p[:payload][:batch_uuid]).first

    failed = Pipeline.new(500, p[:payload], 'Error from validators_save')
                     .then(&batch_touch)

    assert_equal 500, failed.code
    assert_equal 'Error from validators_save', failed.message
    assert_nil batch.reload.gathered_at
  end

  test 'epoch_get' do
    VCR.use_cassette('epoch_get') do
      # Show that the pipeline runs & the expected values are not empty.
      p = Pipeline.new(200, @testnet_initial_payload)
                  .then(&batch_set)
                  .then(&epoch_get)

      assert_equal 200, p.code
      assert_not_nil p.payload[:epoch]
      assert_not_nil p.payload[:batch_uuid]

      # Find the EpochHistory record and show that the values match
      epoch = EpochHistory.where(batch_uuid: p.payload[:batch_uuid]).first
      assert_equal p.payload[:epoch], epoch.epoch
      assert_equal p.payload[:batch_uuid], epoch.batch_uuid
      assert_not_nil epoch.current_slot
      assert_not_nil epoch.slot_index
      assert_not_nil epoch.slots_in_epoch
    end
  end

  test 'epoch_get with fail_over' do
    # We need to stub both the cli call (using minitest stub)
    # plus the POST https://api.testnet.solana.com/ call (using VCR)
    json_data = File.read("#{Rails.root}/test/json/validators.json")
    SolanaCliService.stub(:request, json_data, ['validators', @testnet_url]) do
      VCR.use_cassette('epoch_get_with_fail_over') do
        fail_over_payload = {
          # This assumes that there is no RPC server running on the localhost!
          config_urls: [
            @local_url,
            @testnet_url
          ],
          network: 'testnet'
        }

        p = Pipeline.new(200, fail_over_payload)
                    .then(&batch_set)
                    .then(&epoch_get)

        assert_equal 200, p.code
        assert_not_nil p.payload[:epoch]
        assert_not_nil p.payload[:batch_uuid]

        # Find the EpochHistory record and show that the values match
        epoch = EpochHistory.where(batch_uuid: p.payload[:batch_uuid]).first
        assert_equal p.payload[:epoch], epoch.epoch
        assert_equal p.payload[:batch_uuid], epoch.batch_uuid
        assert_not_nil epoch.current_slot
        assert_not_nil epoch.slot_index
        assert_not_nil epoch.slots_in_epoch
      end
    end
  end

  test 'epoch_get with no response' do
    VCR.use_cassette('epoch_get_no_response') do
      no_response_payload = {
        # This assumes that there is no RPC server running on the localhost!
        config_urls: [@local_url],
        network: 'testnet'
      }

      p = Pipeline.new(200, no_response_payload)
                  .then(&batch_set)
                  .then(&epoch_get)

      assert_equal 500, p.code
    end
  end

  test "validator_history_update with stubbed validators" do
    assert_equal 0, ValidatorHistory.count

    json_data = {
      "validators": [
        {
          "identityPubkey": "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr"
        },
        {
          "identityPubkey": "6X8sHQkmxRVh7oR94VjsfffmQYPoGZ62Fp8gt4QivszH"
        }
      ]
    }.to_json

    v = create(:validator, account: "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr")

    SolanaCliService.stub(:request, json_data, ["validators", @testnet_url]) do
      VCR.use_cassette("validator_history_update") do
        p = Pipeline.new(200, @testnet_initial_payload)
                    .then(&batch_set)
                    .then(&validator_history_update)

        validator_histories = ValidatorHistory.where(batch_uuid: p.payload[:batch_uuid])

        assert_equal 200, p.code
        assert validator_histories.size == 1
        assert validator_histories.first.validator, v
      end
    end
  end

  test "validator_history_update reads commissionBps from Agave CLI v4.1+" do
    json_data = {
      "validators": [
        {
          "identityPubkey": "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr",
          "commissionBps": 700
        }
      ]
    }.to_json

    create(:validator, account: "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr")

    SolanaCliService.stub(:request, json_data, ["validators", @testnet_url]) do
      VCR.use_cassette("validator_history_update") do
        p = Pipeline.new(200, @testnet_initial_payload)
                    .then(&batch_set)
                    .then(&validator_history_update)

        validator_history = ValidatorHistory.find_by(batch_uuid: p.payload[:batch_uuid])

        assert_equal 200, p.code
        assert_equal 7, validator_history.commission
      end
    end
  end

  test "validator_history_update still reads commission from older CLIs" do
    json_data = {
      "validators": [
        {
          "identityPubkey": "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr",
          "commission": 5
        }
      ]
    }.to_json

    create(:validator, account: "4wjZmBoiwQ2s3fEL1og4gUcgWNtJoEkXNdG1yMW44nzr")

    SolanaCliService.stub(:request, json_data, ["validators", @testnet_url]) do
      VCR.use_cassette("validator_history_update") do
        p = Pipeline.new(200, @testnet_initial_payload)
                    .then(&batch_set)
                    .then(&validator_history_update)

        validator_history = ValidatorHistory.find_by(batch_uuid: p.payload[:batch_uuid])

        assert_equal 200, p.code
        assert_equal 5, validator_history.commission
      end
    end
  end

  test "cli_validator_commission converts basis points like getVoteAccounts" do
    assert_equal 7, cli_validator_commission({ "commissionBps" => 700 })
    assert_equal 8, cli_validator_commission({ "commissionBps" => 750 })
    assert_equal 0, cli_validator_commission({ "commissionBps" => 0 })
    assert_equal 100, cli_validator_commission({ "commissionBps" => 10_000 })
    assert_equal 5, cli_validator_commission({ "commission" => 5, "commissionBps" => 500 })
    assert_nil cli_validator_commission({})
  end

  test "validator_history_update returns no validator from blacklist" do
    assert_equal 0, ValidatorHistory.count

    json_data = File.read("#{Rails.root}/test/json/validators_from_blacklist.json")
    SolanaCliService.stub(:request, json_data, ["validators", @testnet_url]) do
      VCR.use_cassette("validator_history_update_blacklist") do
        p = Pipeline.new(200, @testnet_initial_payload)
                    .then(&batch_set)
                    .then(&validator_history_update)

        validator_histories = ValidatorHistory.where(batch_uuid: p.payload[:batch_uuid])

        assert_equal 200, p.code
        assert_empty validator_histories
      end
    end
  end

  test "validator_history_update with validator_histories without validator relations" do
    assert_equal 0, ValidatorHistory.count

    json_data = File.read("#{Rails.root}/test/json/validators.json")
    SolanaCliService.stub(:request, json_data, ["validators", @testnet_url]) do
      VCR.use_cassette("validator_history_update") do
        p = Pipeline.new(200, @testnet_initial_payload)
                    .then(&batch_set)
                    .then(&validator_history_update)

        validator_histories = ValidatorHistory.where(batch_uuid: p.payload[:batch_uuid])

        assert_equal 200, p.code
        assert validator_histories.count.zero?
      end
    end
  end

  test 'check_epoch removes epoch history when check fails' do
    VCR.use_cassette('check_epoch') do
      # Show that the pipeline runs & the expected values are not empty.
      p = Pipeline.new(200, @testnet_initial_payload)

      # First, save the epoch
      assert_difference 'EpochHistory.count' do
        p = p.then(&batch_set)
                      .then(&epoch_get)
      end

      # Then, if epoch is different - removes epoch
      assert_difference 'EpochHistory.count', -1 do
        p.then(&check_epoch)
      end
    end
  end

  test 'program_accounts' do
    config_program_pubkey = 'Config1111111111111111111111111111111111111'

    VCR.use_cassette('testnet_program_accounts') do
      # Show that the pipeline runs & the expected values are not empty.
      p = Pipeline.new(200, @testnet_initial_payload)
                  .then(&program_accounts)

      assert_equal 1386, p.payload[:program_accounts].size
    end

    VCR.use_cassette('mainnet_program_accounts') do
      # Show that the pipeline runs & the expected values are not empty.
      p = Pipeline.new(200, @mainnet_initial_payload)
                  .then(&program_accounts)

      assert_equal 870, p.payload[:program_accounts].size
    end
  end

  test '#validators_info_save updates data for existing validators' do
    #  To skip validators_info_get
    payload = @mainnet_initial_payload.merge(
      validators_info: @validators_info
    )

    create(:validator, :mainnet, account: '61QB1Evn9E3noQtpJm4auFYyHSXS5FPgqKtPgwJJfEQk')

    VCR.use_cassette('validators_info_save') do
      p = Pipeline.new(200, payload)
                  .then(&program_accounts)
                  .then(&validators_info_save)
      assert_equal 1, Validator.count

      validator = Validator.find_by(account: '61QB1Evn9E3noQtpJm4auFYyHSXS5FPgqKtPgwJJfEQk')
      assert_equal 'Meyerbro', validator.name
      assert_equal 'meyerbro', validator.keybase_id
      assert_equal 'Since epoch 196 (Jun 2021) - AMD EPYC 10Gbps NYC DC', validator.details
      assert_equal 'https://meyerbro.s3.eu-west-2.amazonaws.com/meyerbro-validator-logo.jpg', validator.avatar_url
      assert_equal 'https://tinyurl.com/meyerbro', validator.www_url
    end
  end

  test '#validators_info_save does not save incorrect attributes' do
    #  To skip validators_info_get
    payload = @mainnet_initial_payload.merge(
      validators_info: @validators_info
    )

    create(:validator, :mainnet, account: '7MTjmteQHhthwwTZhUzsc2dP4NBvGNRqj8jzdqNxHFGE', avatar_url: nil)

    VCR.use_cassette('validators_info_save') do
      p = Pipeline.new(200, payload)
                  .then(&program_accounts)
                  .then(&validators_info_save)
      assert_equal 1, Validator.count

      validator = Validator.find_by(account: '7MTjmteQHhthwwTZhUzsc2dP4NBvGNRqj8jzdqNxHFGE')
      assert_equal 'web34ever', validator.name
      assert_equal 'web34ever', validator.keybase_id
      assert_equal 'Crypto is going mainstream. We help you go upstream', validator.details
      assert_nil validator.avatar_url
      assert_nil validator.www_url
    end
  end

  test 'find_invalid_configs' do
    #  To skip validators_info_get
    payload = @mainnet_initial_payload.merge(
      validators_info: @validators_info
    )

    VCR.use_cassette('find_invalid_configs') do
      p = Pipeline.new(200, payload)
                  .then(&program_accounts)

      assert_equal 899, p.payload[:validators_info].size
      assert_equal 904, p.payload[:program_accounts].size

      config_account = p.payload[:program_accounts][0]['account']['data']['parsed']['info']['keys'][1]
      config_account['signer'] = false

      p = p.then(&find_invalid_configs)

      # One vailidator has info set to empty hash due to having false signer.
      assert_equal config_account['pubkey'], p.payload[:false_signers].first[1]['pubkey']
      assert_equal [
          "4En2EzuCGjsXDAmWpecmQz2Z2sBrPZAfrDqP35qcTUhu",
          "H4hqVttu3AXbUZeUGtV5hxQRg1VUDMXdMzz84P76PLhN",
          "DPe3AebFaHfSRJjt1rcFWZWfSUsEa3MmLpBLZNheLUXx",
          "3j1hSHKYgLVydvv35DmcELex7YfoKSV4E7biK765ECZb"
        ],
        p.payload[:duplicated_configs].values.flatten
    end
  end

  test 'remove_invalid_configs' do
    #  To skip validators_info_get
    payload = @mainnet_initial_payload.merge(
      validators_info: @validators_info
    )

    VCR.use_cassette('remove_invalid_configs') do
      p = Pipeline.new(200, payload)
                  .then(&program_accounts)

      assert_equal 899, p.payload[:validators_info].size
      assert_equal 904, p.payload[:program_accounts].size

      config_account = p.payload[:program_accounts][0]['account']['data']['parsed']['info']['keys'][1]
      config_account['signer'] = false

      p = p.then(&find_invalid_configs)
           .then(&remove_invalid_configs)

      # One validator has info set to empty hash due to having false signer.
      assert_equal 898, p.payload[:validators_info].size
    end
  end

  test "validators_save creates VoteAccountHistory with correct attributes" do
    network = "testnet"
    batch_uuid = SecureRandom.uuid
    payload = {
      code: 200,
      payload: {
        network: network,
        batch_uuid: batch_uuid,
        epoch_slot_index: 1,
        validators_reduced: {
          "A" => {
            "vote_account" => "VA1",
            "commission" => 5,
            "last_vote" => 123,
            "credits" => 456,
            "credits_current" => 10,
            "activated_stake" => 789,
            "gossip_ip_port" => "1.2.3.4:8001",
            "version" => "1.17.15",
            "client" => "solana-validator"
          }
        }
      }
    }
    result = validators_save.call(Pipeline.new(200, payload[:payload]))
    assert_equal 200, result[:code]
    validator = Validator.find_by(network: network, account: "A")
    assert validator.present?
    vote_account = validator.vote_accounts.find_by(account: "VA1")
    assert vote_account.present?
    history = vote_account.vote_account_histories.find_by(batch_uuid: batch_uuid)
    assert history.present?
    assert_equal 5, history.commission
    assert_equal 123, history.last_vote
    assert_equal 456, history.credits
    assert_equal 10, history.credits_current
    assert_equal 789, history.activated_stake
    assert_equal "1.17.15", history.software_version
    assert_equal "solana-validator", history.software_client
  end

  test "validators_save uses software_version and software_client from validator_score_v1 if payload values are nil" do
    network = "testnet"
    batch_uuid = SecureRandom.uuid
    validator = Validator.create!(network: network, account: "A")
    score = validator.create_validator_score_v1!(software_version: "3.1.4", software_client: "ScoreClient")
    payload = {
      code: 200,
      payload: {
        network: network,
        batch_uuid: batch_uuid,
        epoch_slot_index: 1,
        validators_reduced: {
          "A" => {
            "vote_account" => "VA1",
            "commission" => 5,
            "last_vote" => 123,
            "credits" => 456,
            "credits_current" => 10,
            "activated_stake" => 789,
            "gossip_ip_port" => "1.2.3.4:8001",
            "version" => nil,
            "client" => nil
          }
        }
      }
    }
    result = validators_save.call(Pipeline.new(200, payload[:payload]))
    assert_equal 200, result[:code]
    validator = Validator.find_by(network: network, account: "A")
    assert validator.present?
    vote_account = validator.vote_accounts.find_by(account: "VA1")
    assert vote_account.present?
    history = vote_account.vote_account_histories.find_by(batch_uuid: batch_uuid)
    assert history.present?
    assert_equal 5, history.commission
    assert_equal 123, history.last_vote
    assert_equal 456, history.credits
    assert_equal 10, history.credits_current
    assert_equal 789, history.activated_stake
    assert_equal "3.1.4", history.software_version
    assert_equal "ScoreClient", history.software_client
  end

  test 'find_invalid_configs treats records with missing or unsigned identity key as invalid without failing' do
    payload = @mainnet_initial_payload.merge(
      program_accounts: [
        config_account('ValidConfig1', [info_key, { 'pubkey' => 'ValidIdentity1', 'signer' => true }]),
        config_account('ShortConfig1', [info_key]),
        config_account('UnsignedConfig1', [info_key, { 'pubkey' => 'ValidIdentity1', 'signer' => false }]),
        config_account('NoSignerFlagConfig1', [info_key, { 'pubkey' => 'ValidIdentity1' }]),
        config_account('NilIdentityConfig1', [info_key, nil]),
        config_account('EmptyKeysConfig1', [])
      ]
    )

    p = Pipeline.new(200, payload).then(&find_invalid_configs)

    assert_equal 200, p.code
    assert_equal %w[ShortConfig1 UnsignedConfig1 NoSignerFlagConfig1 NilIdentityConfig1].sort, p.payload[:false_signers].keys.sort
    assert_empty p.payload[:duplicated_configs]
  end

  test 'forged unsigned validator info does not overwrite validator data' do
    validator = create(:validator, :mainnet, account: 'VictimIdentity1', name: 'Original')
    payload = @mainnet_initial_payload.merge(
      program_accounts: [
        config_account('LegitConfig1', [info_key, { 'pubkey' => 'VictimIdentity1', 'signer' => true }]),
        config_account('ForgedConfig1', [info_key, { 'pubkey' => 'VictimIdentity1', 'signer' => false }])
      ],
      validators_info: [
        { 'identityPubkey' => 'VictimIdentity1', 'infoPubkey' => 'LegitConfig1', 'info' => { 'name' => 'Legit Name' } },
        {
          'identityPubkey' => 'VictimIdentity1',
          'infoPubkey' => 'ForgedConfig1',
          'info' => { 'name' => 'Forged <img src=x onerror="alert(1)">' }
        }
      ]
    )

    p = Pipeline.new(200, payload)
                .then(&find_invalid_configs)
                .then(&remove_invalid_configs)
                .then(&validators_info_save)

    assert_equal 200, p.code
    assert_equal 'Legit Name', validator.reload.name
    assert_equal 'LegitConfig1', validator.info_pub_key
  end

  test 'validators_info_save strips html from text fields' do
    validator = create(:validator, :mainnet, account: 'HtmlIdentity1')
    payload = @mainnet_initial_payload.merge(
      validators_info: [
        {
          'identityPubkey' => 'HtmlIdentity1',
          'infoPubkey' => 'HtmlConfig1',
          'info' => {
            'name' => 'Chorus & One <img src=x onerror="window.__pocVal=1">',
            'keybaseUsername' => '</a><iframe srcdoc="<script>alert(1)</script>">keybase',
            'details' => 'Fast &lt;img src=x onerror=alert(1)&gt; validator <b>since 2021</b>'
          }
        }
      ]
    )

    p = Pipeline.new(200, payload).then(&validators_info_save)

    assert_equal 200, p.code
    validator.reload
    assert_equal 'Chorus & One', validator.name
    assert_equal 'keybase', validator.keybase_id
    assert_equal 'Fast img src=x onerror=alert(1) validator since 2021', validator.details
  end

  private

  def info_key
    { 'pubkey' => 'Va1idator1nfo111111111111111111111111111111', 'signer' => false }
  end

  def config_account(pubkey, keys)
    {
      'pubkey' => pubkey,
      'account' => { 'data' => { 'parsed' => { 'info' => { 'keys' => keys } } } }
    }
  end
end
