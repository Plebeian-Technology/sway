# frozen_string_literal: true

module SwayApiClient
  class Error < StandardError
    # HTTP status, or nil when no response arrived.
    attr_reader :status
    attr_reader :code

    def initialize(message, status: nil, code: nil)
      super(message)
      @status = status
      @code = code
    end
  end

  class ConfigurationError < Error; end

  class UnauthorizedError < Error; end

  class ForbiddenError < Error; end

  class NotFoundError < Error; end

  class ServerError < Error; end

  class NetworkError < Error; end

  class RateLimitedError < Error
    # Seconds, or nil when the response has no usable Retry-After header.
    attr_reader :retry_after

    def initialize(message, status: nil, code: nil, retry_after: nil)
      super(message, status: status, code: code)
      @retry_after = retry_after
    end
  end
end
