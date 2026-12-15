# frozen_string_literal: true

require "bigdecimal"

module SquareRb
  module Metrics
    module_function

    def summarize(purchases)
      by_currency = {}
      total_count = 0

      purchases.each do |purchase|
        total_count += 1
        entry = by_currency[purchase.currency] ||= {
          count: 0,
          net_amount: 0,
          decimal_amount: BigDecimal("0")
        }
        entry[:count] += 1
        entry[:net_amount] += purchase.net_amount
        entry[:decimal_amount] += purchase.decimal_amount
      end

      {
        count: total_count,
        by_currency: by_currency
      }
    end
  end
end
