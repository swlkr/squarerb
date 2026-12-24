# frozen_string_literal: true

require "erb"
require "time"
require "uri"

module SquareRb
  class Client
    attr_reader :config, :access_token, :host, :api_version

    def initialize(access_token, config = nil, host: nil, api_version: nil,
                   open_timeout: nil, read_timeout: nil)
      @config = config || SquareRb.configuration
      if access_token.nil? || access_token.to_s.strip.empty?
        raise ConfigurationError, "Square access token is required"
      end

      @access_token = access_token.to_s
      @host = @config.validate_host!(host.nil? ? @config.host : host)
      @api_version = api_version || @config.api_version
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    def locations
      get("locations").fetch("locations", [])
    end

    def active_locations(merchant_id: nil)
      active = locations.select { |location| location["status"] == "ACTIVE" }
      if merchant_id && (active.empty? || !active.all? { |location| location["merchant_id"] == merchant_id })
        raise MerchantMismatchError, "Square locations do not match the seller"
      end

      active
    end

    def payments_page(location_id: nil, begin_time: nil, end_time: nil,
                      updated_at_begin_time: nil, updated_at_end_time: nil,
                      sort_field: nil, sort_order: nil, cursor: nil, limit: nil, **extra)
      params = {
        location_id: location_id,
        begin_time: format_time(begin_time),
        end_time: format_time(end_time),
        updated_at_begin_time: format_time(updated_at_begin_time),
        updated_at_end_time: format_time(updated_at_end_time),
        sort_field: sort_field,
        sort_order: sort_order,
        cursor: cursor,
        limit: limit
      }.merge(extra).compact

      response = get("payments", params)
      items = response.fetch("payments", [])
      next_cursor = response["cursor"]
      next_cursor = nil if next_cursor.to_s.empty?

      {
        payments: items,
        cursor: next_cursor,
        has_more: !next_cursor.nil?
      }
    end

    def each_payment_page(location_id: nil, begin_time: nil, end_time: nil,
                          updated_at_begin_time: nil, updated_at_end_time: nil,
                          sort_field: "UPDATED_AT", sort_order: "ASC", limit: nil, **extra, &block)
      return enum_for(:each_payment_page, location_id: location_id, begin_time: begin_time,
                                          end_time: end_time, updated_at_begin_time: updated_at_begin_time,
                                          updated_at_end_time: updated_at_end_time,
                                          sort_field: sort_field, sort_order: sort_order,
                                          limit: limit, **extra) unless block_given?

      cursor = nil
      seen_cursors = {}

      loop do
        page = payments_page(
          location_id: location_id,
          begin_time: begin_time,
          end_time: end_time,
          updated_at_begin_time: updated_at_begin_time,
          updated_at_end_time: updated_at_end_time,
          sort_field: sort_field,
          sort_order: sort_order,
          cursor: cursor,
          limit: limit,
          **extra
        )
        yield page[:payments]

        next_cursor = page[:cursor]
        break unless page[:has_more] && next_cursor && !seen_cursors[next_cursor]

        seen_cursors[next_cursor] = true
        cursor = next_cursor
      end
    end

    def each_payment(location_id: nil, begin_time: nil, end_time: nil,
                     updated_at_begin_time: nil, updated_at_end_time: nil,
                     sort_field: "UPDATED_AT", sort_order: "ASC", limit: nil, **extra, &block)
      return enum_for(:each_payment, location_id: location_id, begin_time: begin_time,
                                     end_time: end_time, updated_at_begin_time: updated_at_begin_time,
                                     updated_at_end_time: updated_at_end_time,
                                     sort_field: sort_field, sort_order: sort_order,
                                     limit: limit, **extra) unless block_given?

      each_payment_page(
        location_id: location_id,
        begin_time: begin_time,
        end_time: end_time,
        updated_at_begin_time: updated_at_begin_time,
        updated_at_end_time: updated_at_end_time,
        sort_field: sort_field,
        sort_order: sort_order,
        limit: limit,
        **extra
      ) { |items| items.each(&block) }
    end

    def payments(pages: nil, **params)
      all_payments = []
      cursor = params.delete(:cursor)
      seen_cursors = {}
      fetched_pages = 0

      loop do
        break if pages && fetched_pages >= pages.to_i

        page = payments_page(**params, cursor: cursor)
        all_payments.concat(page[:payments])
        fetched_pages += 1

        next_cursor = page[:cursor]
        break unless page[:has_more] && next_cursor && !seen_cursors[next_cursor]

        seen_cursors[next_cursor] = true
        cursor = next_cursor
      end

      all_payments
    end

    def payment(id)
      get("payments/#{ERB::Util.url_encode(id.to_s)}").fetch("payment")
    end

    def order(id)
      get("orders/#{ERB::Util.url_encode(id.to_s)}").fetch("order")
    end

    def batch_retrieve_orders(ids, location_id: nil)
      unique_ids = Array(ids).map(&:to_s).map(&:strip).reject(&:empty?).uniq
      return {} if unique_ids.empty?

      unique_ids.each_slice(100).each_with_object({}) do |batch, result|
        payload = { order_ids: batch, location_id: location_id }.compact
        orders = post("orders/batch-retrieve", payload).fetch("orders", [])
        orders.each do |order_data|
          order_id = order_data["id"] if order_data.is_a?(Hash)
          result[order_id] = order_data if order_id
        end
      end
    end

    def customer(id)
      get("customers/#{ERB::Util.url_encode(id.to_s)}").fetch("customer")
    end

    def bulk_retrieve_customers(ids)
      unique_ids = Array(ids).map(&:to_s).map(&:strip).reject(&:empty?).uniq
      return {} if unique_ids.empty?

      unique_ids.each_slice(100).each_with_object({}) do |batch, result|
        responses = post("customers/bulk-retrieve", { customer_ids: batch }).fetch("responses", {})
        responses.each do |customer_id, entry|
          customer_data = entry["customer"]
          result[customer_id] = customer_data if customer_data.is_a?(Hash)
        end
      end
    end

    def resolve_purchase(payment)
      PurchaseResolver.new(self).resolve(payment)
    end

    def each_purchase(location_id:, created_since:, finish:, updated_since: nil,
                      checkpoint: nil, overlap: PurchaseResolver::DEFAULT_OVERLAP, &block)
      PurchaseResolver.new(self).each_purchase(
        location_id: location_id,
        created_since: created_since,
        finish: finish,
        updated_since: updated_since,
        checkpoint: checkpoint,
        overlap: overlap,
        &block
      )
    end

    def get(path, params = {}, headers = {})
      request(path, method: :get, params: params, headers: headers)
    end

    def post(path, body = {}, headers = {})
      request(path, method: :post, body: body, headers: headers)
    end

    def request(path, method: :get, params: {}, body: nil, headers: {})
      clean_path = path.to_s.delete_prefix("/")
      uri = URI::HTTPS.build(host: host, path: "/v2/#{clean_path}")
      uri.query = URI.encode_www_form(params) if params && !params.empty?

      request_headers = {
        "Authorization" => "Bearer #{access_token}",
        "Square-Version" => api_version
      }.merge(headers)

      HTTP.request(
        method: method,
        uri: uri,
        headers: request_headers,
        body: body,
        open_timeout: @open_timeout.nil? ? config.open_timeout : @open_timeout,
        read_timeout: @read_timeout.nil? ? config.read_timeout : @read_timeout
      )
    end

    private

    def format_time(value)
      return nil if value.nil?
      return value.utc.iso8601(6) if value.is_a?(Time)

      value.to_s
    end
  end
end
