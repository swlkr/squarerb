# frozen_string_literal: true

module SquareRb
  class Configuration
    PRODUCTION_HOST = "connect.squareup.com"
    SANDBOX_HOST = "connect.squareupsandbox.com"
    HOSTS = [PRODUCTION_HOST, SANDBOX_HOST].freeze
    DEFAULT_API_VERSION = "2026-11-18"
    DEFAULT_SCOPES = %w[MERCHANT_PROFILE_READ ORDERS_READ PAYMENTS_READ CUSTOMERS_READ].freeze

    attr_writer :application_id, :application_secret, :redirect_uri, :host
    attr_accessor :api_version, :scopes, :open_timeout, :read_timeout, :max_retries, :retry_delay

    def initialize
      @application_id = nil
      @application_secret = nil
      @redirect_uri = nil
      @host = nil
      @api_version = DEFAULT_API_VERSION
      @scopes = DEFAULT_SCOPES.dup
      @open_timeout = 10
      @read_timeout = 30
      @max_retries = 3
      @retry_delay = 1.0
    end

    def application_id
      @application_id.nil? ? ENV["SQUARE_APPLICATION_ID"] : @application_id
    end

    def application_secret
      @application_secret.nil? ? ENV["SQUARE_APPLICATION_SECRET"] : @application_secret
    end

    def redirect_uri
      @redirect_uri.nil? ? ENV["SQUARE_REDIRECT_URI"] : @redirect_uri
    end

    def host
      @host.nil? ? ENV.fetch("SQUARE_HOST", PRODUCTION_HOST) : @host
    end

    def environment=(value)
      case value.to_s
      when "production"
        @host = PRODUCTION_HOST
      when "sandbox"
        @host = SANDBOX_HOST
      else
        raise ArgumentError, "Unknown Square environment: #{value}"
      end
    end

    def production?
      host == PRODUCTION_HOST
    end

    def sandbox?
      host == SANDBOX_HOST
    end

    def configured?
      [application_id, application_secret, redirect_uri].all? { |value| !value.to_s.strip.empty? }
    end

    def validate_host!(value = host)
      raise ArgumentError, "Unknown Square host: #{value}" unless HOSTS.include?(value)

      value
    end
  end
end
