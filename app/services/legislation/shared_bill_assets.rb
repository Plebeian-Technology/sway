# frozen_string_literal: true

require "aws-sdk-s3"
require "digest"
require "securerandom"

module Legislation
  # @lat: [[shared-bill-assets#Sharing public bill downloads]]
  class SharedBillAssets
    KINDS = %w[catalog legistar pdf reader text].freeze
    LEASE_SECONDS = 120
    HEADER_LIMIT = 512

    def self.enabled?
      SharedAssetStore.enabled?
    end

    def self.fetch(kind:, key:, ttl:, provider:, validate:, max_bytes:, force: false, on_hit: nil, &source)
      raise ArgumentError, "Unknown bill asset kind" unless KINDS.include?(kind)

      store = connect
      return yield unless store

      asset = new(store, kind, key, ttl, max_bytes, validate)
      bytes = asset.acquire(force)
      if bytes
        Traffic.cache_hit(provider)
        on_hit&.call(asset.checked_at)
        return bytes
      end

      asset.populate(&source)
    end

    def self.connect
      SharedAssetStore.open
    rescue => error
      SwayLogging.warn("shared_bill_assets.configuration_failed", error: error.class.name)
      nil
    end
    private_class_method :connect

    attr_reader :checked_at

    def initialize(store, kind, key, ttl, limit, validate)
      @store = store
      @location = {bucket: store.bucket, key: "bill-assets/v1/#{kind}/#{Digest::SHA256.hexdigest(key)}"}
      @ttl = ttl
      @limit = limit
      @validate = validate
      @checked_at = Time.current.to_i
      @claim = nil
    end

    def acquire(force)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LEASE_SECONDS + 2
      delay = 0.1
      while @store.available?
        body, etag = read
        now = Time.current.to_i
        unless pending?(body, now)
          hit = unpack(body, now) unless force
          return hit if hit

          @claim = put("pending #{now} #{SecureRandom.hex}", etag)
          return nil if @claim
        end
        raise IOError, "Bill asset wait expired" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep(delay)
        delay = [delay * 2, 2.0].min
      end
      nil
    rescue => error
      warn_failure(error)
      nil
    end

    def populate
      bytes = yield
      bytes
    ensure
      publish(bytes) if @claim
    end

    private

    def read
      body = +"".b
      response = @store.client.get_object(**@location) do |chunk|
        raise IOError, "Bill asset exceeds limit" if body.bytesize + chunk.bytesize > @limit + HEADER_LIMIT

        body << chunk
      end
      raise IOError, "Missing bill asset ETag" if response.etag.blank?

      [body, response.etag]
    rescue Aws::S3::Errors::NoSuchKey
      ["", nil]
    rescue Seahorse::Client::NetworkingError
      @store.defer_requests
      raise
    end

    def pending?(body, now)
      match = /\Apending (\d{1,12}) [a-f0-9]{32}\z/.match(body)
      match && (now - match[1].to_i).between?(0, LEASE_SECONDS - 1)
    end

    def unpack(body, now)
      header, _, bytes = body.partition("\n")
      return if header.bytesize > HEADER_LIMIT

      location, timestamp, digest = header.split(" ", 3)
      return unless location == @location.fetch(:key) && timestamp&.match?(/\A\d{1,12}\z/)
      return unless (now - timestamp.to_i).between?(0, @ttl - 1)
      return unless digest == Digest::SHA256.hexdigest(bytes) && valid?(bytes)

      @checked_at = timestamp.to_i
      bytes
    end

    def valid?(bytes)
      bytes.bytesize.between?(1, @limit) && @validate.call(bytes)
    rescue => error
      warn_failure(error)
      false
    end

    def publish(bytes)
      return unless @store.available?

      body = if bytes && valid?(bytes)
        "#{@location.fetch(:key)} #{Time.current.to_i} #{Digest::SHA256.hexdigest(bytes)}\n".b << bytes.b
      else
        "released"
      end
      put(body, @claim)
    rescue => error
      warn_failure(error)
    end

    def put(body, etag)
      condition = etag ? {if_match: etag} : {if_none_match: "*"}
      result = @store.client.put_object(**@location, **condition, body: body)
      raise IOError, "Missing bill asset ETag" if result.etag.blank?

      result.etag
    rescue Aws::S3::Errors::ServiceError => error
      raise unless %w[PreconditionFailed ConditionalRequestConflict].include?(error.code)

      nil
    rescue Seahorse::Client::NetworkingError
      @store.defer_requests
      raise
    end

    def warn_failure(error)
      SwayLogging.warn("shared_bill_assets.unavailable", error: error.class.name)
    end
  end
end
