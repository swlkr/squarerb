# frozen_string_literal: true

require_relative "../test_helper"

class TestClient < Minitest::Test
  include HTTPStubHelper

  def setup
    SquareRb.reset
  end

  def test_rejects_missing_token_and_unknown_host
    assert_raises(SquareRb::ConfigurationError) { SquareRb::Client.new("") }
    assert_raises(ArgumentError) { SquareRb::Client.new("tok", host: "unknown.example.com") }
  end

  def test_active_locations_filters_and_verifies_merchant
    handler = lambda do |req|
      assert_equal "/v2/locations", req[:path]
      assert_equal ["Bearer tok"], req[:headers]["authorization"]
      assert_equal [SquareRb::Configuration::DEFAULT_API_VERSION], req[:headers]["square-version"]
      json_response(
        locations: [
          { id: "loc-1", name: "Main", status: "ACTIVE", merchant_id: "seller-1" },
          { id: "loc-2", name: "Closed", status: "INACTIVE", merchant_id: "seller-1" }
        ]
      )
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok", host: SquareRb::Configuration::SANDBOX_HOST)
      active = client.active_locations(merchant_id: "seller-1")
      assert_equal ["loc-1"], active.map { |l| l["id"] }

      assert_raises(SquareRb::MerchantMismatchError) do
        client.active_locations(merchant_id: "other-seller")
      end
    end
  end

  def test_order_and_payment_url_encode_ids
    handler = lambda do |req|
      case req[:path]
      when "/v2/orders/ord%201%2F2"
        json_response(order: { id: "ord 1/2" })
      when "/v2/payments/pay%201"
        json_response(payment: { id: "pay 1" })
      else
        raise "Unexpected path: #{req[:path]}"
      end
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      assert_equal "ord 1/2", client.order("ord 1/2")["id"]
      assert_equal "pay 1", client.payment("pay 1")["id"]
    end
  end

  def test_payments_pagination_and_repeat_cursor_guard
    calls = 0
    handler = lambda do |req|
      calls += 1
      query = URI.decode_www_form(URI("https://x#{req[:path]}").query.to_s).to_h
      case query["cursor"]
      when nil
        json_response(payments: [{ id: "p1" }], cursor: "c2")
      when "c2"
        json_response(payments: [{ id: "p2" }], cursor: "c2") # repeats cursor
      end
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      results = client.each_payment(location_id: "loc-1", begin_time: Time.utc(2026, 1, 1)).to_a
      assert_equal %w[p1 p2], results.map { |p| p["id"] }
      assert_equal 2, calls
    end
  end

  def test_payments_pages_limit
    handler = lambda do |req|
      query = URI.decode_www_form(URI("https://x#{req[:path]}").query.to_s).to_h
      if query["cursor"].nil?
        json_response(payments: [{ id: "p1" }], cursor: "c2")
      else
        json_response(payments: [{ id: "p2" }], cursor: "c3")
      end
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      assert_equal %w[p1], client.payments(pages: 1, location_id: "loc-1").map { |p| p["id"] }
      assert_equal %w[p1 p2], client.payments(pages: 2, location_id: "loc-1").map { |p| p["id"] }
    end
  end

  def test_gzip_response_and_square_v2_errors
    payload = JSON.generate(order: { id: "gz-order" })
    gzipped = StringIO.new
    gz = Zlib::GzipWriter.new(gzipped)
    gz.write(payload)
    gz.close

    handler = lambda do |req|
      if req[:path] == "/v2/orders/gz-order"
        FakeResponse.new(code: "200", message: "OK", body: gzipped.string, headers: { "Content-Encoding" => "gzip" })
      else
        json_response(
          { errors: [{ category: "INVALID_REQUEST_ERROR", code: "NOT_FOUND", detail: "Order not found" }] },
          code: "404",
          message: "Not Found"
        )
      end
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      assert_equal "gz-order", client.order("gz-order")["id"]

      err = assert_raises(SquareRb::APIError) { client.order("missing") }
      assert_equal 404, err.status
      assert_match(/Order not found/, err.message)
      assert_equal "NOT_FOUND", err.errors.first["code"]
    end
  end

  def test_batch_retrieve_orders
    handler = lambda do |req|
      assert_equal "POST", req[:method]
      assert_equal "/v2/orders/batch-retrieve", req[:path]
      body = JSON.parse(req[:body])
      assert_equal %w[ord-1 ord-2], body["order_ids"]
      assert_equal "loc-1", body["location_id"]
      json_response(orders: [{ id: "ord-1", state: "COMPLETED" }, { id: "ord-2", state: "COMPLETED" }])
    end

    with_http_stub(handler) do
      orders = SquareRb::Client.new("tok").batch_retrieve_orders(["ord-1", "ord-2", "ord-1"], location_id: "loc-1")
      assert_equal %w[ord-1 ord-2], orders.keys.sort
    end
  end

  def test_retries_on_429_and_5xx_then_succeeds
    SquareRb.configuration.retry_delay = 0
    attempts = 0
    handler = lambda do |_req|
      attempts += 1
      if attempts == 1
        json_response({ errors: [{ code: "RATE_LIMITED" }] }, code: "429", message: "Too Many Requests",
                                                              headers: { "Retry-After" => "0" })
      elsif attempts == 2
        json_response({ message: "Unavailable" }, code: "503", message: "Service Unavailable")
      else
        json_response(locations: [{ id: "loc-1", status: "ACTIVE" }])
      end
    end

    with_http_stub(handler) do
      locations = SquareRb::Client.new("tok").locations
      assert_equal 3, attempts
      assert_equal ["loc-1"], locations.map { |l| l["id"] }
    end
  end

  def test_raises_after_exhausting_retries
    SquareRb.configuration.max_retries = 2
    SquareRb.configuration.retry_delay = 0
    attempts = 0
    handler = lambda do |_req|
      attempts += 1
      json_response({ message: "Rate limited" }, code: "429", message: "Too Many Requests")
    end

    with_http_stub(handler) do
      err = assert_raises(SquareRb::APIError) { SquareRb::Client.new("tok").locations }
      assert_equal 429, err.status
      assert_equal 3, attempts
    end
  end
end
