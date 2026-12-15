# frozen_string_literal: true

require_relative "../test_helper"

class TestOAuth < Minitest::Test
  include HTTPStubHelper

  def setup
    SquareRb.reset
    SquareRb.configure do |c|
      c.application_id = "sq0idp-app"
      c.application_secret = "sq0csp-secret"
      c.redirect_uri = "https://example.test/auth/square/callback"
      c.host = SquareRb::Configuration::PRODUCTION_HOST
    end
  end

  def teardown
    SquareRb.reset
  end

  def test_authorize_url_production_includes_session_false
    url = URI(SquareRb::OAuth.new.authorize_url(state: "abc123"))
    assert_equal "connect.squareup.com", url.host
    assert_equal "/oauth2/authorize", url.path

    params = URI.decode_www_form(url.query).to_h
    assert_equal "sq0idp-app", params["client_id"]
    assert_equal "https://example.test/auth/square/callback", params["redirect_uri"]
    assert_equal "MERCHANT_PROFILE_READ ORDERS_READ PAYMENTS_READ CUSTOMERS_READ", params["scope"]
    assert_equal "abc123", params["state"]
    assert_equal "false", params["session"]
  end

  def test_authorize_url_sandbox_omits_session_by_default
    oauth = SquareRb::OAuth.new(host: SquareRb::Configuration::SANDBOX_HOST)
    url = URI(oauth.authorize_url(state: "xyz"))
    assert_equal "connect.squareupsandbox.com", url.host

    params = URI.decode_www_form(url.query).to_h
    refute params.key?("session")
  end

  def test_authorize_url_requires_state_and_config
    assert_raises(ArgumentError) { SquareRb::OAuth.new.authorize_url(state: "  ") }

    SquareRb.reset
    assert_raises(SquareRb::ConfigurationError) { SquareRb::OAuth.new(application_id: "", redirect_uri: "").authorize_url(state: "ok") }
  end

  def test_exchange_code_returns_token
    expires = (Time.now.utc + 30 * 86_400).iso8601
    handler = lambda do |req|
      assert_equal "POST", req[:method]
      assert_equal "/oauth2/token", req[:path]
      body = JSON.parse(req[:body])
      assert_equal "authorization_code", body["grant_type"]
      assert_equal "auth-code", body["code"]
      assert_equal "https://example.test/auth/square/callback", body["redirect_uri"]
      assert_equal "sq0idp-app", body["client_id"]
      assert_equal "sq0csp-secret", body["client_secret"]

      json_response(
        merchant_id: "ML_SELLER",
        access_token: "acc-1",
        refresh_token: "ref-1",
        expires_at: expires,
        token_type: "bearer"
      )
    end

    with_http_stub(handler) do
      token = SquareRb::OAuth.new.exchange_code("auth-code")
      assert_instance_of SquareRb::Token, token
      assert_equal "ML_SELLER", token.merchant_id
      assert_equal "acc-1", token.access_token
      assert_equal "ref-1", token.refresh_token
      assert_equal Time.iso8601(expires), token.expires_at
      refute token.expiring_soon?
      refute token.expired?
      assert_equal "ML_SELLER", token.to_h["merchant_id"]
    end
  end

  def test_refresh_token_and_expiring_soon
    soon = (Time.now.utc + 3600).iso8601
    handler = lambda do |req|
      body = JSON.parse(req[:body])
      assert_equal "refresh_token", body["grant_type"]
      assert_equal "old-refresh", body["refresh_token"]
      refute body.key?("code")

      json_response(
        merchant_id: "ML_SELLER",
        access_token: "acc-2",
        refresh_token: "ref-2",
        expires_at: soon
      )
    end

    with_http_stub(handler) do
      token = SquareRb::OAuth.new.refresh_token("old-refresh")
      assert_equal "acc-2", token.access_token
      assert token.expiring_soon?
      refute token.expired?
    end
  end

  def test_revoke_token_sends_client_auth_header
    handler = lambda do |req|
      assert_equal "/oauth2/revoke", req[:path]
      assert_equal ["Client sq0csp-secret"], req[:headers]["authorization"]
      body = JSON.parse(req[:body])
      assert_equal "sq0idp-app", body["client_id"]
      assert_equal "acc-1", body["access_token"]
      json_response(success: true)
    end

    with_http_stub(handler) do
      res = SquareRb::OAuth.new.revoke_token(access_token: "acc-1")
      assert_equal true, res["success"]
    end
  end

  def test_raises_api_error_on_http_failure
    handler = ->(_req) { json_response({ message: "Invalid code" }, code: "400", message: "Bad Request") }

    with_http_stub(handler) do
      err = assert_raises(SquareRb::APIError) { SquareRb::OAuth.new.exchange_code("bad") }
      assert_equal 400, err.status
      assert_match(/Invalid code/, err.message)
    end
  end

  def test_raises_network_error_on_timeout
    handler = ->(_req) { raise Net::OpenTimeout, "execution expired" }

    with_http_stub(handler) do
      err = assert_raises(SquareRb::NetworkError) { SquareRb::OAuth.new.exchange_code("code") }
      assert_match(/Could not reach Square/, err.message)
    end
  end
end
