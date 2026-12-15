# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "minitest/autorun"
require "squarerb"

module HTTPStubHelper
  FakeResponse = Struct.new(:code, :message, :body, :headers, keyword_init: true) do
    def [](key)
      headers.find { |k, _| k.casecmp?(key.to_s) }&.last
    end

    def is_a?(klass)
      if klass == Net::HTTPSuccess
        code.to_i >= 200 && code.to_i < 300
      else
        super
      end
    end
  end

  class FakeHTTP
    attr_accessor :host, :port, :use_ssl, :open_timeout, :read_timeout

    def initialize(host, port, captured, handler)
      @host = host
      @port = port
      @captured = captured
      @handler = handler
    end

    def request(req)
      entry = {
        method: req.method,
        path: req.path,
        headers: req.to_hash,
        body: req.body,
        host: @host,
        port: @port,
        use_ssl: @use_ssl,
        open_timeout: @open_timeout,
        read_timeout: @read_timeout
      }
      @captured << entry
      @handler.call(entry)
    end
  end

  def with_http_stub(handler)
    captured = []
    sc = Net::HTTP.singleton_class
    sc.alias_method(:__squarerb_orig_new, :new)
    sc.remove_method(:new)
    sc.define_method(:new) do |host, port|
      FakeHTTP.new(host, port, captured, handler)
    end
    yield captured
  ensure
    if sc && sc.method_defined?(:__squarerb_orig_new)
      sc.remove_method(:new) if sc.method_defined?(:new)
      sc.alias_method(:new, :__squarerb_orig_new)
      sc.remove_method(:__squarerb_orig_new)
    end
  end

  def json_response(data = nil, code: "200", message: "OK", headers: {}, **kwargs)
    payload = data.nil? ? kwargs : data
    FakeResponse.new(code: code.to_s, message: message, body: JSON.generate(payload), headers: headers)
  end
end
