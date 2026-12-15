# frozen_string_literal: true

require_relative "../test_helper"

class TestConfiguration < Minitest::Test
  def setup
    @saved_env = ENV.to_h.slice(
      "SQUARE_APPLICATION_ID",
      "SQUARE_APPLICATION_SECRET",
      "SQUARE_REDIRECT_URI",
      "SQUARE_HOST"
    )
    %w[SQUARE_APPLICATION_ID SQUARE_APPLICATION_SECRET SQUARE_REDIRECT_URI SQUARE_HOST].each do |key|
      ENV.delete(key)
    end
    SquareRb.reset
  end

  def teardown
    SquareRb.reset
    %w[SQUARE_APPLICATION_ID SQUARE_APPLICATION_SECRET SQUARE_REDIRECT_URI SQUARE_HOST].each do |key|
      ENV[key] = @saved_env[key]
    end
  end

  def test_defaults
    config = SquareRb.configuration
    assert_equal SquareRb::Configuration::PRODUCTION_HOST, config.host
    assert_equal SquareRb::Configuration::DEFAULT_API_VERSION, config.api_version
    assert_equal %w[MERCHANT_PROFILE_READ ORDERS_READ PAYMENTS_READ CUSTOMERS_READ], config.scopes
    assert_equal 10, config.open_timeout
    assert_equal 30, config.read_timeout
    assert config.production?
    refute config.sandbox?
    refute SquareRb.configured?
  end

  def test_reads_env_dynamically_when_not_explicitly_set
    ENV["SQUARE_APPLICATION_ID"] = "app-1"
    ENV["SQUARE_APPLICATION_SECRET"] = "secret-1"
    ENV["SQUARE_REDIRECT_URI"] = "https://example.test/callback"
    ENV["SQUARE_HOST"] = "connect.squareupsandbox.com"

    assert SquareRb.configured?
    assert_equal "app-1", SquareRb.configuration.application_id
    assert_equal "connect.squareupsandbox.com", SquareRb.configuration.host
    assert SquareRb.configuration.sandbox?
  end

  def test_configure_block_overrides_env
    ENV["SQUARE_APPLICATION_ID"] = "from-env"
    SquareRb.configure do |c|
      c.application_id = "from-config"
      c.application_secret = "sec"
      c.redirect_uri = "https://app.test/cb"
      c.environment = :sandbox
    end

    assert_equal "from-config", SquareRb.configuration.application_id
    assert_equal SquareRb::Configuration::SANDBOX_HOST, SquareRb.configuration.host
    assert SquareRb.configured?
  end

  def test_rejects_unknown_environment_and_host
    assert_raises(ArgumentError) { SquareRb.configuration.environment = :staging }
    assert_raises(ArgumentError) { SquareRb.configuration.validate_host!("evil.example.com") }
  end
end
