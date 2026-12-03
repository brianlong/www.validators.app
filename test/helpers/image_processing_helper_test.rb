# frozen_string_literal: true

require 'test_helper'
require 'webmock/minitest'

class ImageProcessingHelperTest < ActiveSupport::TestCase
  include ImageProcessingHelper

  class DummyImageObj
    IMAGE_TYPES = %w[image/png image/jpeg image/gif].freeze
    attr_accessor :avatar_url, :id, :class_name
    def initialize(url, id = 1)
      @avatar_url = url
      @id = id
    end
    def self.name
      'DummyImageObj'
    end
  end

  def setup
    @logger = Logger.new('/dev/null')
    @dummy = DummyImageObj.new('https://s3.amazonaws.com/keybase_processed_uploads/3af995d21a8fe4cec4d6e83104f87205_360_360.jpg', 123)
    @file_type = 'image/png'
    @tmp_file_path = Rails.root.join('tmp', 'dummyimageobj_123_tmp.png').to_s
    File.write(@tmp_file_path, 'test')
  end

  def teardown
    File.delete(@tmp_file_path) if File.exist?(@tmp_file_path)
    File.delete(@tmp_file_path.gsub('.png', '.svg')) if File.exist?(@tmp_file_path.gsub('.png', '.svg'))
    File.delete(@tmp_file_path.gsub('.png', '.png')) if File.exist?(@tmp_file_path.gsub('.png', '.png'))
  end

  test 'set_tmp_file_path returns correct path' do
    path = set_tmp_file_path(@file_type, @dummy)
    assert_equal @tmp_file_path, path
  end

  test 'image_file_md5 returns correct hash' do
    File.write(@tmp_file_path, 'abc')
    assert_equal Digest::MD5.hexdigest('abc'), image_file_md5(@tmp_file_path)
  end

  test 'process_image_file copies svg file' do
    svg_path = @tmp_file_path.gsub('.png', '.svg')
    File.write(svg_path, '<svg></svg>')
    dest_path = @tmp_file_path.gsub('.png', '_copy.svg')
    result = process_image_file(svg_path, @tmp_file_path.gsub('.png', '_copy'))
    assert File.exist?(dest_path)
    assert_equal dest_path, result
  end

  test 'process_and_save_image logs and returns file if exists' do
    File.write(@tmp_file_path, 'abc')
    result = process_and_save_image(@tmp_file_path, @tmp_file_path.gsub('.png', ''), @logger)
    assert result.nil? || File.exist?(result)
  end

  test 'download_tmp_file returns nil for wrong type' do
    stub_request(:get, 'https://example.com/bad').to_return(body: 'bad', headers: { 'Content-Type' => 'text/html' })
    dummy = DummyImageObj.new('https://example.com/bad', 456)
    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
  end

  test 'download_tmp_file downloads and saves actual image' do
    VCR.use_cassette('helpers/image_processing_helper/download_tmp_file') do
      with_public_dns do
        file = download_tmp_file('avatar_url', @dummy, @logger)
        assert File.exist?(file)
        assert_match(/dummyimageobj_123_tmp\.\w+/, file)
        File.delete(file) if File.exist?(file)
      end
    end
  end

  test 'download_tmp_file rejects http urls' do
    dummy = DummyImageObj.new('http://example.com/image.png', 456)
    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
    assert_not_requested :get, 'http://example.com/image.png'
  end

  test 'download_tmp_file rejects hosts resolving to private addresses' do
    %w[127.0.0.1 10.1.2.3 169.254.169.254 192.168.1.1 172.16.0.5 100.64.0.1 0.0.0.0 ::1 fd00::1 ::ffff:127.0.0.1].each do |address|
      dummy = DummyImageObj.new('https://internal.example.com/image.png', 456)
      stub(:resolve_host_addresses, [address]) do
        assert_nil download_tmp_file('avatar_url', dummy, @logger), "expected #{address} to be blocked"
      end
    end
    assert_not_requested :get, 'https://internal.example.com/image.png'
  end

  test 'download_tmp_file reports blocked urls to appsignal' do
    dummy = DummyImageObj.new('http://example.com/image.png', 456)
    reported = []

    Appsignal.stub(:send_error, ->(error, &_block) { reported << error }) do
      with_public_dns do
        assert_nil download_tmp_file('avatar_url', dummy, @logger)
      end
    end

    assert_equal 1, reported.size
    assert_instance_of ImageProcessingHelper::UnsafeImageUrlError, reported.first
  end

  test 'download_tmp_file rejects host when any resolved address is private' do
    dummy = DummyImageObj.new('https://mixed.example.com/image.png', 456)
    stub(:resolve_host_addresses, ['93.184.216.34', '127.0.0.1']) do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
    assert_not_requested :get, 'https://mixed.example.com/image.png'
  end

  test 'download_tmp_file does not follow redirects to private addresses' do
    stub_request(:get, 'https://public.example.com/image.png')
      .to_return(status: 302, headers: { 'Location' => 'https://internal.example.com/secret' })
    resolver = ->(host) { host == 'internal.example.com' ? ['10.0.0.1'] : ['93.184.216.34'] }
    dummy = DummyImageObj.new('https://public.example.com/image.png', 456)

    stub(:resolve_host_addresses, resolver) do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
    assert_not_requested :get, 'https://internal.example.com/secret'
  end

  test 'download_tmp_file does not follow redirects to http' do
    stub_request(:get, 'https://public.example.com/image.png')
      .to_return(status: 301, headers: { 'Location' => 'http://public.example.com/image.png' })
    dummy = DummyImageObj.new('https://public.example.com/image.png', 456)

    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
    assert_not_requested :get, 'http://public.example.com/image.png'
  end

  test 'download_tmp_file follows redirects to public https addresses' do
    stub_request(:get, 'https://public.example.com/image.png')
      .to_return(status: 302, headers: { 'Location' => 'https://cdn.example.com/image.png' })
    stub_request(:get, 'https://cdn.example.com/image.png')
      .to_return(body: 'png-bytes', headers: { 'Content-Type' => 'image/png' })
    dummy = DummyImageObj.new('https://public.example.com/image.png', 789)

    with_public_dns do
      file = download_tmp_file('avatar_url', dummy, @logger)
      assert File.exist?(file)
      assert_equal 'png-bytes', File.read(file)
      File.delete(file)
    end
  end

  test 'download_tmp_file stops after too many redirects' do
    stub_request(:get, 'https://loop.example.com/image.png')
      .to_return(status: 302, headers: { 'Location' => 'https://loop.example.com/image.png' })
    dummy = DummyImageObj.new('https://loop.example.com/image.png', 456)

    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
    assert_requested :get, 'https://loop.example.com/image.png', times: ImageProcessingHelper::MAX_REDIRECTS + 1
  end

  test 'download_tmp_file rejects svg images' do
    stub_request(:get, 'https://example.com/image.svg')
      .to_return(body: '<svg onload="alert(1)"></svg>', headers: { 'Content-Type' => 'image/svg+xml' })
    dummy_class = Class.new(DummyImageObj) { const_set(:IMAGE_TYPES, %w[image/png image/svg+xml].freeze) }
    dummy = dummy_class.new('https://example.com/image.svg', 456)

    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
  end

  test 'download_tmp_file rejects files larger than the limit' do
    oversized = (ImageProcessingHelper::MAX_DOWNLOAD_SIZE + 1).to_s
    stub_request(:get, 'https://example.com/huge.png')
      .to_return(body: 'x', headers: { 'Content-Type' => 'image/png', 'Content-Length' => oversized })
    dummy = DummyImageObj.new('https://example.com/huge.png', 456)

    with_public_dns do
      assert_nil download_tmp_file('avatar_url', dummy, @logger)
    end
  end

  private

  def with_public_dns(&block)
    stub(:resolve_host_addresses, ['93.184.216.34'], &block)
  end
end
