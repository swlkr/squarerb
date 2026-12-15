# frozen_string_literal: true

module SquareRb
  class Error < StandardError; end
  class ConfigurationError < Error; end
  class NetworkError < Error; end
  class MerchantMismatchError < Error; end
  class CurrencyMismatchError < Error; end

  class APIError < Error
    attr_reader :status, :response_body, :errors

    def initialize(message, status: nil, response_body: nil, errors: nil)
      super(message)
      @status = status
      @response_body = response_body
      @errors = errors
    end
  end
end
