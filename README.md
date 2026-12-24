# SquareRb

A lightweight Ruby client for Square OAuth2, the Square v2 API (Locations, Payments, Orders), split-tender purchase reconciliation, and metrics/attribution export.

## Installation

Add this line to your application's Gemfile:

```ruby
gem "squarerb", "~> 0.2.0"
```

And then execute:

```bash
$ bundle install
```

## Configuration

Configure globally in an initializer (e.g., `config/initializers/square_rb.rb`), or rely on environment variables (`SQUARE_APPLICATION_ID`, `SQUARE_APPLICATION_SECRET`, `SQUARE_REDIRECT_URI`, `SQUARE_HOST`):

```ruby
SquareRb.configure do |config|
  config.application_id     = ENV["SQUARE_APPLICATION_ID"]
  config.application_secret = ENV["SQUARE_APPLICATION_SECRET"]
  config.redirect_uri       = ENV["SQUARE_REDIRECT_URI"]
  config.host               = ENV.fetch("SQUARE_HOST", SquareRb::Configuration::PRODUCTION_HOST)
  config.api_version        = "2026-11-18"
end
```

## Usage

### OAuth2 Flow

```ruby
oauth = SquareRb::OAuth.new

# 1. Build authorization URL (adds session=false on production automatically)
url = oauth.authorize_url(state: SecureRandom.hex(32))

# 2. Exchange authorization code for a SquareRb::Token
token = oauth.exchange_code(params[:code])
token.merchant_id
token.access_token
token.refresh_token
token.expires_at
token.expiring_soon? # true if expiring within 24 hours

# 3. Refresh an expiring token
fresh = oauth.refresh_token(token.refresh_token)

# 4. Revoke access
oauth.revoke_token(access_token: token.access_token)
```

### Locations, Payments, and Orders

```ruby
client = SquareRb::Client.new(token.access_token)

# Fetch active locations and verify they belong to the expected merchant
locations = client.active_locations(merchant_id: token.merchant_id)

# Cursor-based pagination
since = Time.now.utc - 7 * 86_400
page = client.payments_page(location_id: locations.first["id"], begin_time: since)
page[:payments]
page[:cursor]
page[:has_more]

# Iterate all payments across pages
client.each_payment(location_id: locations.first["id"], begin_time: since) do |payment|
  puts payment["id"]
end

# Fetch a single order or payment
order = client.order("order_123")
payment = client.payment("payment_123")
```

### Purchase Reconciliation & Attribution

`each_purchase` handles checkpoint overlap windows, skips unpaid open orders, resolves split-tender orders across payments, nets refunds, validates currency consistency, and yields `SquareRb::Purchase` records:

```ruby
purchases = []
client.each_purchase(
  location_id: "loc_123",
  created_since: start_at,
  checkpoint: last_checkpoint,
  finish: Time.now.utc
) do |purchase|
  purchases << purchase
  # purchase.purchase_key       => "order/ord_1" or "payment/pay_1"
  # purchase.net_amount         => 700 (minor units)
  # purchase.decimal_amount     => BigDecimal("7.0")
  # purchase.tender_payment_ids => ["pay_a", "pay_b"]
end

# Export attribution-ready NDJSON
ndjson = SquareRb::Attribution.serialize_ndjson(
  purchases,
  advertiser_id: "17",
  merchant_id: token.merchant_id
)

# Summarize totals by currency
summary = SquareRb::Metrics.summarize(purchases)
```

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
