# frozen_string_literal: true

require "time"

module SquareRb
  class Token
    attr_reader :merchant_id, :access_token, :refresh_token, :expires_at,
                :token_type, :short_lived, :raw

    def self.from_response(data)
      raise APIError, "Invalid Square token response" unless data.is_a?(Hash)

      merchant_id = fetch_required(data, "merchant_id")
      access_token = fetch_required(data, "access_token")
      refresh_token = fetch_required(data, "refresh_token")
      raw_expires = fetch_required(data, "expires_at")
      expires_at = raw_expires.is_a?(Time) ? raw_expires.utc : Time.iso8601(raw_expires.to_s).utc

      new(
        merchant_id: merchant_id,
        access_token: access_token,
        refresh_token: refresh_token,
        expires_at: expires_at,
        token_type: data["token_type"],
        short_lived: data["short_lived"],
        raw: data
      )
    rescue ArgumentError => e
      raise APIError, "Invalid Square token expiration: #{e.message}"
    end

    def self.fetch_required(data, key)
      value = data[key]
      raise APIError, "Square token response missing #{key}" if value.nil? || value.to_s.strip.empty?

      value
    end

    def initialize(merchant_id:, access_token:, refresh_token:, expires_at:,
                   token_type: nil, short_lived: nil, raw: nil)
      @merchant_id = merchant_id
      @access_token = access_token
      @refresh_token = refresh_token
      @expires_at = expires_at.is_a?(Time) ? expires_at.utc : Time.iso8601(expires_at.to_s).utc
      @token_type = token_type
      @short_lived = short_lived
      @raw = raw || {}
    end

    def expiring_soon?(within: 86_400, now: Time.now.utc)
      expires_at <= now + within
    end

    def expired?(now: Time.now.utc)
      expires_at <= now
    end

    def to_h
      raw.merge(
        "merchant_id" => merchant_id,
        "access_token" => access_token,
        "refresh_token" => refresh_token,
        "expires_at" => expires_at.utc.iso8601
      )
    end
  end
end
