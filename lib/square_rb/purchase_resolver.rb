# frozen_string_literal: true

require "time"

module SquareRb
  class PurchaseResolver
    DEFAULT_OVERLAP = 3600

    attr_reader :client

    def initialize(client)
      @client = client
      @orders_cache = {}
      @payments_cache = {}
      @customers_cache = {}
    end

    def resolve(payment)
      return nil unless payment.fetch("status") == "COMPLETED"

      order_id = present_string(payment["order_id"])
      order = order_id ? fetch_order(order_id) : nil
      payments = order ? paid_order_tenders(order, payment) : [payment]
      return nil if payments.empty?

      currency = payment.fetch("total_money").fetch("currency")
      key = order_id ? "order/#{order_id}" : "payment/#{payment.fetch('id')}"
      buyer = extract_buyer(payments, order)

      Purchase.new(
        purchase_key: key,
        order_id: order_id,
        payment_id: order_id ? nil : payment.fetch("id"),
        merchant_id: present_string(payment["merchant_id"]),
        location_id: present_string(payment["location_id"]),
        purchased_at: payments.map { |part| payment_time(part) }.max,
        net_amount: payments.sum { |part| net_amount(part, currency) },
        currency: currency,
        tender_payment_ids: payments.map { |part| part.fetch("id") },
        customer_id: buyer[:customer_id],
        email: buyer[:email],
        address: buyer[:address]
      )
    end

    def each_purchase(location_id:, created_since:, finish:, updated_since: nil, checkpoint: nil,
                      overlap: DEFAULT_OVERLAP, &block)
      return enum_for(:each_purchase, location_id: location_id, created_since: created_since,
                                      finish: finish, updated_since: updated_since,
                                      checkpoint: checkpoint, overlap: overlap) unless block_given?

      created_time = parse_time(created_since)
      finish_time = parse_time(finish)
      window_start = compute_window_start(created_time, updated_since, checkpoint, overlap)
      return false if window_start >= finish_time

      client.each_payment_page(
        location_id: location_id,
        begin_time: created_time,
        updated_at_begin_time: window_start,
        updated_at_end_time: finish_time,
        sort_field: "UPDATED_AT",
        sort_order: "ASC"
      ) do |page_payments|
        preload_page(page_payments, location_id: location_id)
        page_payments.each do |payment|
          purchase = resolve(payment)
          yield purchase if purchase
        end
      end

      true
    end

    private

    def preload_page(page_payments, location_id:)
      completed = page_payments.select { |payment| payment["status"] == "COMPLETED" }
      completed.each { |payment| @payments_cache[payment["id"]] = payment if payment["id"] }

      order_ids = completed.filter_map { |payment| present_string(payment["order_id"]) }.uniq
                           .reject { |id| @orders_cache.key?(id) }
      if order_ids.any?
        fetched_orders = client.batch_retrieve_orders(order_ids, location_id: location_id)
        order_ids.each { |id| @orders_cache[id] = fetched_orders[id] }
      end

      customer_ids = completed.filter_map do |payment|
        order = @orders_cache[present_string(payment["order_id"])]
        next unless needs_customer_lookup?(payment, order)

        present_string(payment["customer_id"]) || present_string(order && order["customer_id"])
      end.uniq.reject { |id| @customers_cache.key?(id) }
      return if customer_ids.empty?

      fetched_customers = client.bulk_retrieve_customers(customer_ids)
      customer_ids.each { |id| @customers_cache[id] = fetched_customers[id] }
    rescue APIError => e
      raise unless [403, 404].include?(e.status)

      customer_ids&.each { |id| @customers_cache[id] = nil }
    end

    def needs_customer_lookup?(payment, order)
      recipients = order_recipients(order)
      has_email = present_string(payment["buyer_email_address"]) ||
                  recipients.any? { |r| present_string(r["email_address"]) }
      has_address = recipients.any? { |r| normalize_address(r["address"]) } ||
                    normalize_address(payment["shipping_address"]) ||
                    normalize_address(payment["billing_address"])
      !has_email || !has_address
    end

    def fetch_order(order_id)
      return @orders_cache[order_id] if @orders_cache.key?(order_id)

      @orders_cache[order_id] = client.order(order_id)
    end

    def fetch_payment(payment_id)
      return @payments_cache[payment_id] if @payments_cache.key?(payment_id)

      @payments_cache[payment_id] = client.payment(payment_id)
    end

    def paid_order_tenders(order, payment)
      paid = order["state"] == "COMPLETED" ||
        (order["state"] == "OPEN" && order.dig("net_amount_due_money", "amount")&.zero?)
      return [] unless paid

      # An order can contain a payment from before the import window.
      ids = Array(order["tenders"]).map do |tender|
        present_string(tender["payment_id"]) || tender.fetch("id")
      end

      payment_id = payment.fetch("id")
      (ids | [payment_id]).filter_map do |id|
        part = id == payment_id ? payment : fetch_payment(id)
        part if part.fetch("status") == "COMPLETED"
      end
    end

    def extract_buyer(payments, order)
      customer_id = payments.filter_map { |part| present_string(part["customer_id"]) }.first ||
                    present_string(order && order["customer_id"])

      recipients = order_recipients(order)
      email = payments.filter_map { |part| present_string(part["buyer_email_address"]) }.first ||
              recipients.filter_map { |r| present_string(r["email_address"]) }.first

      address = recipients.filter_map { |r| normalize_address(r["address"]) }.first ||
                payments.filter_map { |part| normalize_address(part["shipping_address"]) }.first ||
                payments.filter_map { |part| normalize_address(part["billing_address"]) }.first

      if customer_id && (email.nil? || address.nil?)
        customer = fetch_customer(customer_id)
        if customer
          email ||= present_string(customer["email_address"])
          address ||= normalize_address(customer["address"])
        end
      end

      { customer_id: customer_id, email: email, address: address }
    end

    def order_recipients(order)
      return [] unless order.is_a?(Hash)

      Array(order["fulfillments"]).filter_map do |fulfillment|
        next unless fulfillment.is_a?(Hash)

        fulfillment.dig("shipment_details", "recipient") ||
          fulfillment.dig("delivery_details", "recipient") ||
          fulfillment.dig("pickup_details", "recipient")
      end
    end

    def fetch_customer(customer_id)
      return @customers_cache[customer_id] if @customers_cache.key?(customer_id)

      @customers_cache[customer_id] = client.customer(customer_id)
    rescue APIError => e
      raise unless [403, 404].include?(e.status)

      @customers_cache[customer_id] = nil
    end

    def normalize_address(raw)
      return nil unless raw.is_a?(Hash)

      address1 = present_string(raw["address_line_1"])
      return nil unless address1

      {
        address1: address1,
        address2: present_string(raw["address_line_2"]),
        city: present_string(raw["locality"]),
        state: present_string(raw["administrative_district_level_1"]),
        zip: present_string(raw["postal_code"]),
        country: present_string(raw["country"])
      }
    end

    def payment_time(part)
      timestamp = part.dig("offline_payment_details", "client_created_at") ||
        part.dig("card_details", "card_payment_timeline", "captured_at") ||
        part.fetch("created_at")
      Time.iso8601(timestamp).utc
    end

    def net_amount(part, currency)
      total = part.fetch("total_money")
      refund = part["refunded_money"]
      unless [total, refund].compact.all? { |money| money.fetch("currency") == currency }
        raise CurrencyMismatchError, "Square currency mismatch"
      end

      total.fetch("amount") - (refund ? refund.fetch("amount") : 0)
    end

    def compute_window_start(created_time, updated_since, checkpoint, overlap)
      return parse_time(updated_since) if updated_since
      return [parse_time(checkpoint) - overlap, created_time].max if checkpoint

      created_time
    end

    def parse_time(value)
      return value.utc if value.is_a?(Time)

      Time.iso8601(value.to_s).utc
    end

    def present_string(value)
      str = value.to_s
      str.strip.empty? ? nil : str
    end
  end
end
