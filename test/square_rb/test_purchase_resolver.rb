# frozen_string_literal: true

require_relative "../test_helper"

class TestPurchaseResolver < Minitest::Test
  include HTTPStubHelper

  def payment(id, cents, order_id: nil, status: "COMPLETED", currency: "USD",
              created_at: "2026-11-30T12:00:00Z", refunded: nil, captured_at: nil, offline_at: nil)
    data = {
      "id" => id,
      "status" => status,
      "order_id" => order_id,
      "merchant_id" => "seller-1",
      "location_id" => "loc-1",
      "created_at" => created_at,
      "total_money" => { "amount" => cents, "currency" => currency }
    }
    data["refunded_money"] = { "amount" => refunded, "currency" => currency } if refunded
    data["card_details"] = { "card_payment_timeline" => { "captured_at" => captured_at } } if captured_at
    data["offline_payment_details"] = { "client_created_at" => offline_at } if offline_at
    data
  end

  def test_resolves_standalone_completed_payment_and_timestamp_precedence
    client = SquareRb::Client.new("tok")
    p1 = payment(
      "pay-1", 1250,
      created_at: "2026-11-30T12:00:00Z",
      captured_at: "2026-11-30T12:05:00Z",
      offline_at: "2026-11-30T11:55:00Z"
    )

    purchase = client.resolve_purchase(p1)
    assert_equal "payment/pay-1", purchase.purchase_key
    assert_nil purchase.order_id
    assert_equal "pay-1", purchase.payment_id
    assert_equal 1250, purchase.net_amount
    assert_equal "USD", purchase.currency
    assert_equal Time.iso8601("2026-11-30T11:55:00Z"), purchase.purchased_at
    assert_equal ["pay-1"], purchase.tender_payment_ids

    assert_nil client.resolve_purchase(payment("pay-2", 500, status: "PENDING"))
  end

  def test_resolves_split_tender_order_and_nets_refunds
    card = payment("a", 500, order_id: "ord-1", refunded: 100, captured_at: "2026-11-30T12:10:00Z")
    cash = payment("b", 300, order_id: "ord-1", created_at: "2026-11-30T12:15:00Z")

    handler = lambda do |req|
      case req[:path]
      when "/v2/orders/ord-1"
        json_response(order: { state: "COMPLETED", tenders: [{ id: "a" }, { payment_id: "b" }] })
      when "/v2/payments/b"
        json_response(payment: cash)
      else
        raise "Unexpected path: #{req[:path]}"
      end
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      purchase = client.resolve_purchase(card)
      assert_equal "order/ord-1", purchase.purchase_key
      assert_equal "ord-1", purchase.order_id
      assert_nil purchase.payment_id
      assert_equal 700, purchase.net_amount
      assert_equal Time.iso8601("2026-11-30T12:15:00Z"), purchase.purchased_at
      assert_equal %w[a b], purchase.tender_payment_ids
    end
  end

  def test_open_order_requires_zero_amount_due
    card = payment("a", 400, order_id: "ord-open")

    unpaid_handler = ->(_req) { json_response(order: { state: "OPEN", net_amount_due_money: { amount: 100 } }) }
    with_http_stub(unpaid_handler) do
      assert_nil SquareRb::Client.new("tok").resolve_purchase(card)
    end

    paid_handler = ->(_req) { json_response(order: { state: "OPEN", net_amount_due_money: { amount: 0 }, tenders: [{ id: "a" }] }) }
    with_http_stub(paid_handler) do
      purchase = SquareRb::Client.new("tok").resolve_purchase(card)
      assert_equal 400, purchase.net_amount
    end
  end

  def test_currency_mismatch_raises
    bad = payment("a", 500)
    bad["refunded_money"] = { "amount" => 100, "currency" => "CAD" }

    assert_raises(SquareRb::CurrencyMismatchError) do
      SquareRb::Client.new("tok").resolve_purchase(bad)
    end
  end

  def test_each_purchase_uses_checkpoint_overlap_and_skips_empty_window
    start_at = Time.utc(2026, 11, 29, 0, 0, 0)
    checkpoint = Time.utc(2026, 11, 30, 12, 0, 0).iso8601(6)
    finish = Time.utc(2026, 11, 30, 13, 0, 0)

    seen_queries = []
    handler = lambda do |req|
      seen_queries << URI.decode_www_form(URI("https://x#{req[:path]}").query.to_s).to_h
      json_response(payments: [payment("p1", 250)])
    end

    with_http_stub(handler) do
      client = SquareRb::Client.new("tok")
      found = []
      ran = client.each_purchase(location_id: "loc-1", created_since: start_at, checkpoint: checkpoint, finish: finish) do |p|
        found << p
      end

      assert_equal true, ran
      assert_equal 1, found.size
      assert_equal "2026-11-30T11:00:00.000000Z", seen_queries.first["updated_at_begin_time"]

      # Empty window when finish <= window_start
      ran_empty = client.each_purchase(
        location_id: "loc-1",
        created_since: finish,
        finish: start_at
      ) { |_p| flunk "should not yield" }
      assert_equal false, ran_empty
    end
  end

  def test_extracts_buyer_pii_from_customer_and_order_fulfillments
    pay = payment("p-buyer", 1500, order_id: "ord-buyer").merge("customer_id" => "cust-1")
    customer_calls = 0

    handler = lambda do |req|
      case req[:path]
      when "/v2/orders/ord-buyer"
        json_response(order: {
          state: "COMPLETED",
          tenders: [{ id: "p-buyer" }],
          fulfillments: [{
            shipment_details: {
              recipient: {
                email_address: "buyer@example.com",
                address: {
                  address_line_1: "123 Main St",
                  address_line_2: "Apt 4",
                  locality: "San Diego",
                  administrative_district_level_1: "CA",
                  postal_code: "92101",
                  country: "US"
                }
              }
            }
          }]
        })
      when "/v2/customers/cust-1"
        customer_calls += 1
        json_response(customer: {
          id: "cust-1",
          email_address: "fallback@example.com",
          address: { address_line_1: "999 Other Ave", locality: "LA", administrative_district_level_1: "CA", postal_code: "90001" }
        })
      else
        raise "Unexpected path: #{req[:path]}"
      end
    end

    with_http_stub(handler) do
      purchase = SquareRb::Client.new("tok").resolve_purchase(pay)
      assert_equal "cust-1", purchase.customer_id
      assert_equal "buyer@example.com", purchase.email
      assert_equal({ address1: "123 Main St", address2: "Apt 4", city: "San Diego", state: "CA", zip: "92101", country: "US" }, purchase.address)
      assert_equal 0, customer_calls
    end
  end

  def test_falls_back_to_customer_profile_and_tolerates_missing_customer_scope
    pay = payment("p-pos", 900).merge("customer_id" => "cust-2")

    handler = lambda do |req|
      assert_equal "/v2/customers/cust-2", req[:path]
      json_response(customer: {
        id: "cust-2",
        email_address: "pos@example.com",
        address: {
          address_line_1: "456 Market St",
          locality: "San Francisco",
          administrative_district_level_1: "CA",
          postal_code: "94105",
          country: "US"
        }
      })
    end

    with_http_stub(handler) do
      purchase = SquareRb::Client.new("tok").resolve_purchase(pay)
      assert_equal "cust-2", purchase.customer_id
      assert_equal "pos@example.com", purchase.email
      assert_equal "456 Market St", purchase.address[:address1]
    end

    forbidden = ->(_req) { json_response({ errors: [{ code: "INSUFFICIENT_SCOPES", detail: "Missing CUSTOMERS_READ" }] }, code: "403", message: "Forbidden") }
    with_http_stub(forbidden) do
      purchase = SquareRb::Client.new("tok").resolve_purchase(pay)
      assert_equal "cust-2", purchase.customer_id
      assert_nil purchase.email
      assert_nil purchase.address
    end
  end

  def test_each_purchase_batches_orders_and_customers_per_page
    p1 = payment("pay-1", 1000, order_id: "ord-1").merge("customer_id" => "cust-1")
    p2 = payment("pay-2", 2000, order_id: "ord-2").merge("customer_id" => "cust-2")

    paths = []
    handler = lambda do |req|
      paths << req[:path].split("?").first
      case paths.last
      when "/v2/payments"
        json_response(payments: [p1, p2])
      when "/v2/orders/batch-retrieve"
        json_response(orders: [
          { id: "ord-1", state: "COMPLETED", tenders: [{ id: "pay-1" }] },
          { id: "ord-2", state: "COMPLETED", tenders: [{ id: "pay-2" }] }
        ])
      when "/v2/customers/bulk-retrieve"
        json_response(responses: {
          "cust-1" => { customer: { id: "cust-1", email_address: "one@example.com" } },
          "cust-2" => { customer: { id: "cust-2", email_address: "two@example.com" } }
        })
      else
        raise "Unexpected N+1 call: #{req[:path]}"
      end
    end

    with_http_stub(handler) do
      purchases = SquareRb::Client.new("tok").each_purchase(
        location_id: "loc-1",
        created_since: Time.utc(2026, 11, 29),
        finish: Time.utc(2026, 12, 1)
      ).to_a

      assert_equal %w[/v2/payments /v2/orders/batch-retrieve /v2/customers/bulk-retrieve], paths
      assert_equal %w[one@example.com two@example.com], purchases.map(&:email)
    end
  end
end
