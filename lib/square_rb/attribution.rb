# frozen_string_literal: true

require "json"

module SquareRb
  module Attribution
    module_function

    def serialize_ndjson(purchases, advertiser_id:, merchant_id: nil, io: nil)
      lines = []
      purchases.each do |purchase|
        record = purchase.to_attribution_record(advertiser_id: advertiser_id, merchant_id: merchant_id)
        line = JSON.generate(record)
        if io
          io.puts(line)
        else
          lines << line
        end
      end

      return io if io

      lines.empty? ? "" : "#{lines.join("\n")}\n"
    end
  end
end
