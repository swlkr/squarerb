# frozen_string_literal: true

require_relative "../test_helper"

class TestAttributionAndMetrics < Minitest::Test
  def test_purchase_decimal_amount_status_and_attribution_record
    usd = SquareRb::Purchase.new(
      purchase_key: "order/ord-1",
      order_id: "ord-1",
      payment_id: nil,
      merchant_id: "seller-1",
      purchased_at: Time.utc(2026, 11, 30, 15, 30, 0),
      net_amount: 1234,
      currency: "USD"
    )
    jpy = SquareRb::Purchase.new(
      purchase_key: "payment/pay-2",
      order_id: nil,
      payment_id: "pay-2",
      merchant_id: "seller-1",
      purchased_at: Time.utc(2026, 11, 30, 16, 0, 0),
      net_amount: 500,
      currency: "JPY"
    )

    assert_equal BigDecimal("12.34"), usd.decimal_amount
    assert_equal BigDecimal("500"), jpy.decimal_amount

    assert_equal(
      { order: "ord-1", at: Time.utc(2026, 11, 30, 15, 30, 0), amount: 1234, currency: "USD" },
      usd.to_status_hash
    )

    record = usd.to_attribution_record(advertiser_id: 17)
    assert_equal "seller-1", record[:merchantId]
    assert_equal "17", record[:advertiserId]
    assert_equal "ord-1", record[:orderId]
    assert_nil record[:paymentId]
    assert_equal "2026-11-30T15:30:00.000000Z", record[:conversionAt]
    assert_equal BigDecimal("12.34"), record[:value]

    jpy_record = jpy.to_attribution_record(advertiser_id: 17)
    assert_nil jpy_record[:value]

    ndjson = SquareRb::Attribution.serialize_ndjson([usd, jpy], advertiser_id: 17)
    lines = ndjson.lines.map { |line| JSON.parse(line) }
    assert_equal 2, lines.size
    assert_equal "ord-1", lines[0]["orderId"]
    assert_equal "12.34", lines[0]["value"]
    assert_equal "pay-2", lines[1]["paymentId"]
    assert_nil lines[1]["value"]

    summary = SquareRb::Metrics.summarize([usd, jpy])
    assert_equal 2, summary[:count]
    assert_equal 1, summary[:by_currency]["USD"][:count]
    assert_equal 1234, summary[:by_currency]["USD"][:net_amount]
    assert_equal BigDecimal("12.34"), summary[:by_currency]["USD"][:decimal_amount]
    assert_equal 500, summary[:by_currency]["JPY"][:net_amount]
  end
end
