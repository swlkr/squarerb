# frozen_string_literal: true

require "bigdecimal"
require "time"

module SquareRb
  class Purchase
    ZERO_DECIMAL_CURRENCIES = %w[BIF CLP DJF GNF JPY KMF KRW MGA PYG RWF UGX VND VUV XAF XOF XPF].freeze
    THREE_DECIMAL_CURRENCIES = %w[BHD IQD JOD KWD LYD OMR TND].freeze

    attr_reader :purchase_key, :order_id, :payment_id, :merchant_id, :location_id,
                :purchased_at, :net_amount, :currency, :tender_payment_ids,
                :customer_id, :email, :address

    def initialize(purchase_key:, order_id:, payment_id:, purchased_at:, net_amount:,
                   currency:, tender_payment_ids: [], merchant_id: nil, location_id: nil,
                   customer_id: nil, email: nil, address: nil)
      @purchase_key = purchase_key
      @order_id = order_id
      @payment_id = payment_id
      @merchant_id = merchant_id
      @location_id = location_id
      @purchased_at = purchased_at.is_a?(Time) ? purchased_at.utc : Time.iso8601(purchased_at.to_s).utc
      @net_amount = Integer(net_amount)
      @currency = currency.to_s.upcase
      @tender_payment_ids = Array(tender_payment_ids).freeze
      @customer_id = customer_id
      @email = email
      @address = address&.freeze
    end

    def decimal_amount
      scale = 10**currency_decimals
      BigDecimal(net_amount) / scale
    end

    def currency_decimals
      return 0 if ZERO_DECIMAL_CURRENCIES.include?(currency)
      return 3 if THREE_DECIMAL_CURRENCIES.include?(currency)

      2
    end

    def to_status_hash
      {
        order: order_id || payment_id,
        at: purchased_at,
        amount: net_amount,
        currency: currency
      }
    end

    def to_attribution_record(advertiser_id:, merchant_id: nil)
      {
        merchantId: merchant_id || self.merchant_id,
        advertiserId: advertiser_id.to_s,
        orderId: order_id,
        paymentId: payment_id,
        conversionAt: purchased_at.utc.iso8601(6),
        value: currency == "USD" ? BigDecimal(net_amount) / 100 : nil
      }
    end
  end
end
