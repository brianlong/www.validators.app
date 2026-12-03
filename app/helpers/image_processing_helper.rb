# frozen_string_literal: true

module ImageProcessingHelper
  require "digest/md5"
  require "open-uri"
  require "image_processing/mini_magick"
  require "resolv"
  require "ipaddr"

  IMAGE_SIZE_LIMIT = [320, 320].freeze
  MAX_DOWNLOAD_SIZE = 5.megabytes
  MAX_REDIRECTS = 3
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 10
  BLOCKED_CONTENT_TYPES = %w[image/svg+xml].freeze
  BLOCKED_IP_RANGES = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24
    203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
    ::/128 ::1/128 64:ff9b::/96 fc00::/7 fe80::/10 ff00::/8
  ].map { |range| IPAddr.new(range) }.freeze

  class UnsafeImageUrlError < StandardError; end

  # Downloads a temporary file from the given URL attribute if it is a valid image type.
  def download_tmp_file(url_attr_name, obj_with_image, logger = Rails.logger)
    return unless obj_with_image.send(url_attr_name).present?

    download = safe_image_download(obj_with_image.send(url_attr_name))
    file_type = download.meta["content-type"].to_s.split(";").first.to_s.strip.downcase

    if file_type.in?(obj_with_image.class::IMAGE_TYPES) && !file_type.in?(BLOCKED_CONTENT_TYPES)
      tmp_file = set_tmp_file_path(file_type, obj_with_image)
      IO.copy_stream(download, tmp_file)
      tmp_file
    else
      logger.error("Error downloading file for #{obj_with_image.class.name.downcase} #{obj_with_image.id}: incorrect file type #{file_type}")
      nil
    end
  rescue UnsafeImageUrlError => e
    logger.error("Error downloading file for #{obj_with_image.class.name.downcase} #{obj_with_image.id}: #{e.message}")
    Appsignal.send_error(e) do |transaction|
      transaction.add_tags(
        object_type: obj_with_image.class.name,
        object_id: obj_with_image.id,
        image_url: obj_with_image.send(url_attr_name).to_s
      )
    end
    nil
  end

  # Downloads the image over HTTPS only, from public IP addresses only, validating each redirect hop.
  def safe_image_download(url)
    uri = safe_image_uri(url)

    MAX_REDIRECTS.succ.times do
      begin
        return uri.open(
          redirect: false,
          open_timeout: OPEN_TIMEOUT,
          read_timeout: READ_TIMEOUT,
          content_length_proc: ->(size) { check_download_size(size) },
          progress_proc: ->(size) { check_download_size(size) }
        )
      rescue OpenURI::HTTPRedirect => e
        uri = safe_image_uri(e.uri.to_s)
      end
    end

    raise UnsafeImageUrlError, "too many redirects for #{url}"
  end

  def safe_image_uri(url)
    uri = URI.parse(url.to_s.strip)
    raise UnsafeImageUrlError, "only https urls are allowed: #{url}" unless uri.is_a?(URI::HTTPS) && uri.host.present?

    addresses = resolve_host_addresses(uri.host)
    raise UnsafeImageUrlError, "cannot resolve host: #{uri.host}" if addresses.empty?

    if addresses.any? { |address| blocked_ip?(address) }
      raise UnsafeImageUrlError, "host resolves to a non-public address: #{uri.host}"
    end

    uri
  rescue URI::InvalidURIError, IPAddr::InvalidAddressError
    raise UnsafeImageUrlError, "invalid url: #{url}"
  end

  def resolve_host_addresses(host)
    Resolv.getaddresses(host)
  end

  def blocked_ip?(address)
    ip = IPAddr.new(address)
    ip = ip.native if ip.ipv6? && ip.ipv4_mapped?
    BLOCKED_IP_RANGES.any? { |range| range.family == ip.family && range.include?(ip) }
  end

  def check_download_size(size)
    raise UnsafeImageUrlError, "file is larger than #{MAX_DOWNLOAD_SIZE} bytes" if size.to_i > MAX_DOWNLOAD_SIZE
  end

  # Returns the temporary file path for a given file type and object.
  def set_tmp_file_path(file_type, obj_with_image)
    extension = file_type.split(";").first&.split("/")&.last&.split("+")&.first
    "#{Rails.root}/tmp/#{obj_with_image.class.name.downcase}_#{obj_with_image.id}_tmp.#{extension}"
  end

  # Calculates the MD5 hash of the given image file.
  def image_file_md5(image_file)
    Digest::MD5.file(image_file).hexdigest
  end

  # Processes the image file: converts to PNG (unless SVG), resizes, and returns the output file path.
  def process_image_file(tmp_file, avatar_file_path)
    if tmp_file.end_with?(".svg")
      avatar_file = "#{avatar_file_path}.svg"
      FileUtils.cp(tmp_file, avatar_file)
      return avatar_file
    else
      avatar_file = "#{avatar_file_path}.png"
      ImageProcessing::MiniMagick.source(tmp_file)
                                 .convert("png")
                                 .resize_to_limit(*IMAGE_SIZE_LIMIT)
                                 .call(destination: avatar_file)
      return avatar_file
    end
  rescue ImageProcessing::Error => e
    # Skips animated gifs processing
    return if MiniMagick::Image.new(tmp_file).pages.count > 1
    raise e
  end

  # Processes and saves the image, logging the result. Returns the file path or nil on error.
  def process_and_save_image(tmp_file, avatar_file_path, logger)
    begin
      avatar_file = process_image_file(tmp_file, avatar_file_path)
    rescue => e
      Appsignal.send_error(e)
    end

    if avatar_file && File.exist?(avatar_file)
      logger.info("Prepared file to attach: " + avatar_file)
      avatar_file
    else
      logger.error("Error preparing file to attach: " + avatar_file_path)
      nil
    end
  end
end

