# frozen_string_literal: true

require "ipaddr"
require "json"
require "openssl"

module Legislation
  # @lat: [[configure-shared-bill-assets]]
  class SharedAssetStore
    CONFIG_KEYS = %w[access-key-id bucket endpoint role secret-access-key].freeze
    RESERVED_BUCKET_SETTINGS = %w[SWAY_GCS_BUCKET_ASSETS SWAY_GCS_BUCKET_DB SWAY_GCS_BUCKET_LEGISLATION SWAY_LITESTREAM_BUCKET].freeze
    TAILNET_RANGE = IPAddr.new("100.64.0.0/10")
    CLIENT_LOCK = Mutex.new
    RETRY_DELAY_SECONDS = 30

    attr_reader :client, :bucket

    def self.enabled?
      !Rails.env.test? && !Sway::Settings.legislation.shared_bill_assets_directory.nil?
    end

    def self.open
      return if Rails.env.test?

      settings = Sway::Settings.legislation
      directory = settings.shared_bill_assets_directory
      return unless directory

      CLIENT_LOCK.synchronize do
        return @store if @settings.equal?(settings)

        @store = build(directory)
        @settings = settings
        @store
      end
    end

    def initialize(client, bucket)
      @client = client
      @bucket = bucket.freeze
      @retry_lock = Mutex.new
      @retry_at = nil
    end

    def available?
      @retry_lock.synchronize do
        retry_at = @retry_at
        retry_at.nil? || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= retry_at
      end
    end

    def defer_requests
      @retry_lock.synchronize do
        @retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + RETRY_DELAY_SECONDS
      end
    end

    def self.build(directory)
      raise ArgumentError unless Pathname.new(directory).absolute?

      config = read_config(File.join(directory, "config.json"))
      endpoint = config.fetch("endpoint")
      bucket = config.fetch("bucket")
      raise ArgumentError unless private_endpoint?(endpoint) && dedicated_bucket?(bucket)

      ca_bundle = File.join(directory, "ca.pem")
      ca_stat = File.lstat(ca_bundle)
      raise ArgumentError unless ca_stat.file? && (ca_stat.mode & 0o022).zero?

      OpenSSL::X509::Store.new.add_file(ca_bundle)
      require "aws-sdk-s3"
      credentials = Aws::Credentials.new(config.fetch("access-key-id"), config.fetch("secret-access-key"))
      client = Aws::S3::Client.new(
        endpoint: endpoint, region: "us-east-1", credentials: credentials, force_path_style: true,
        ssl_verify_peer: true, ssl_ca_bundle: ca_bundle, retry_mode: "standard", max_attempts: 2,
        http_open_timeout: 3, http_read_timeout: 10
      )
      new(client, bucket)
    rescue ArgumentError, KeyError, SystemCallError, IOError, JSON::ParserError, OpenSSL::X509::StoreError
      raise ArgumentError, "Invalid shared bill assets configuration", cause: nil
    end

    def self.read_config(path)
      config = File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        stat = file.stat
        raise ArgumentError unless stat.file? && stat.nlink == 1 && [0o400, 0o600].include?(stat.mode & 0o7777)
        raise ArgumentError unless stat.size.between?(1, 4096)

        JSON.parse(file.read(4097).to_s, allow_duplicate_key: false)
      end
      raise ArgumentError unless config.is_a?(Hash) && config.keys.sort == CONFIG_KEYS && config["role"] == "shared-bill-assets"
      raise ArgumentError unless config.values.all? { |value| value.is_a?(String) && /\A[!-~]+\z/.match?(value) }

      config
    end

    def self.private_endpoint?(endpoint)
      match = %r{\Ahttps://(\d{1,3}(?:\.\d{1,3}){3}):9000\z}.match(endpoint)
      return false unless match

      ip = IPAddr.new(match[1].to_s)
      ip.to_s == match[1] && TAILNET_RANGE.include?(ip)
    rescue IPAddr::InvalidAddressError
      false
    end

    def self.dedicated_bucket?(bucket)
      /\A[a-z0-9][a-z0-9-]{1,61}[a-z0-9]\z/.match?(bucket) &&
        bucket != Exchange::Transport::BUCKET &&
        RESERVED_BUCKET_SETTINGS.none? { |name| bucket == SwayDeployConfig[name] }
    end

    private_class_method :build, :read_config, :private_endpoint?, :dedicated_bucket?
  end
end
