# frozen_string_literal: true

require "uri"

module SquareRb
  class OAuth
    attr_reader :config

    def initialize(config = nil, application_id: nil, application_secret: nil,
                   redirect_uri: nil, host: nil, scopes: nil,
                   open_timeout: nil, read_timeout: nil)
      @config = config || SquareRb.configuration
      @application_id = application_id
      @application_secret = application_secret
      @redirect_uri = redirect_uri
      @host = host
      @scopes = scopes
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    def configured?
      [application_id, application_secret, redirect_uri].all? { |value| !value.to_s.strip.empty? }
    end

    def authorize_url(state:, scopes: nil, redirect_uri: nil, session: nil)
      raise ArgumentError, "OAuth state is required" if state.to_s.strip.empty?

      resolved_host = validated_host
      resolved_app_id = require_config!(application_id, "SQUARE_APPLICATION_ID")
      resolved_redirect = require_config!(redirect_uri || self.redirect_uri, "SQUARE_REDIRECT_URI")
      resolved_scopes = Array(scopes || @scopes || config.scopes).map(&:to_s).reject(&:empty?).join(" ")

      query = {
        client_id: resolved_app_id,
        redirect_uri: resolved_redirect,
        scope: resolved_scopes,
        state: state.to_s
      }

      session_value = session.nil? ? (resolved_host == Configuration::PRODUCTION_HOST ? false : nil) : session
      query[:session] = session_value unless session_value.nil?

      "https://#{resolved_host}/oauth2/authorize?#{URI.encode_www_form(query)}"
    end

    def exchange_code(code, redirect_uri: nil)
      raise ArgumentError, "Authorization code is required" if code.to_s.strip.empty?

      obtain_token(
        grant_type: "authorization_code",
        code: code,
        redirect_uri: redirect_uri || require_config!(self.redirect_uri, "SQUARE_REDIRECT_URI")
      )
    end

    def refresh_token(refresh_token)
      raise ArgumentError, "Refresh token is required" if refresh_token.to_s.strip.empty?

      obtain_token(grant_type: "refresh_token", refresh_token: refresh_token)
    end

    def obtain_token(grant_type:, code: nil, redirect_uri: nil, refresh_token: nil)
      resolved_host = validated_host
      payload = {
        client_id: require_config!(application_id, "SQUARE_APPLICATION_ID"),
        client_secret: require_config!(application_secret, "SQUARE_APPLICATION_SECRET"),
        grant_type: grant_type,
        code: code,
        redirect_uri: redirect_uri,
        refresh_token: refresh_token
      }.compact

      uri = URI::HTTPS.build(host: resolved_host, path: "/oauth2/token")
      parsed = HTTP.request(
        method: :post,
        uri: uri,
        body: payload,
        open_timeout: open_timeout,
        read_timeout: read_timeout
      )
      Token.from_response(parsed)
    end

    def revoke_token(access_token: nil, merchant_id: nil, revoke_only_access_token: nil)
      if access_token.to_s.strip.empty? && merchant_id.to_s.strip.empty?
        raise ArgumentError, "Either access_token or merchant_id is required"
      end

      resolved_host = validated_host
      app_id = require_config!(application_id, "SQUARE_APPLICATION_ID")
      secret = require_config!(application_secret, "SQUARE_APPLICATION_SECRET")

      payload = {
        client_id: app_id,
        access_token: access_token,
        merchant_id: merchant_id,
        revoke_only_access_token: revoke_only_access_token
      }.compact

      uri = URI::HTTPS.build(host: resolved_host, path: "/oauth2/revoke")
      HTTP.request(
        method: :post,
        uri: uri,
        headers: { "Authorization" => "Client #{secret}" },
        body: payload,
        open_timeout: open_timeout,
        read_timeout: read_timeout
      )
    end

    private

    def application_id
      @application_id.nil? ? config.application_id : @application_id
    end

    def application_secret
      @application_secret.nil? ? config.application_secret : @application_secret
    end

    def redirect_uri
      @redirect_uri.nil? ? config.redirect_uri : @redirect_uri
    end

    def host
      @host.nil? ? config.host : @host
    end

    def open_timeout
      @open_timeout.nil? ? config.open_timeout : @open_timeout
    end

    def read_timeout
      @read_timeout.nil? ? config.read_timeout : @read_timeout
    end

    def validated_host
      config.validate_host!(host)
    end

    def require_config!(value, name)
      if value.nil? || value.to_s.strip.empty?
        raise ConfigurationError, "Square #{name} is missing. Set ENV['#{name}'] or configure via SquareRb.configure."
      end

      value
    end
  end
end
