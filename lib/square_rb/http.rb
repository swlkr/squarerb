# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "zlib"
require "stringio"
require "openssl"

module SquareRb
  module HTTP
    NETWORK_ERRORS = [
      Net::OpenTimeout,
      Net::ReadTimeout,
      SocketError,
      Errno::ECONNREFUSED,
      Errno::ECONNRESET,
      OpenSSL::SSL::SSLError,
      IOError,
      EOFError
    ].freeze

    module_function

    def request(method:, uri:, headers: {}, body: nil, open_timeout: 10, read_timeout: 30)
      req = build_request(method, uri, headers, body)

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = open_timeout
      http.read_timeout = read_timeout

      response = http.request(req)
      parse_response(response)
    rescue *NETWORK_ERRORS => e
      raise NetworkError, "Could not reach Square: #{e.message}"
    end

    def build_request(method, uri, headers, body)
      req = case method.to_sym
            when :get
              Net::HTTP::Get.new(uri.request_uri)
            when :post
              Net::HTTP::Post.new(uri.request_uri)
            else
              raise ArgumentError, "Unsupported HTTP method: #{method}"
            end

      req["Accept"] = "application/json"
      req["Accept-Encoding"] = "gzip, deflate"

      if body
        req["Content-Type"] = "application/json"
        req.body = body.is_a?(String) ? body : JSON.generate(body)
      end

      headers.each { |key, value| req[key.to_s] = value.to_s unless value.nil? }
      req
    end

    def parse_response(response)
      body = decompress_body(response)
      parsed = parse_json(body)

      unless response.is_a?(Net::HTTPSuccess)
        errors = parsed.is_a?(Hash) && parsed["errors"].is_a?(Array) ? parsed["errors"] : nil
        message = extract_error_message(parsed, errors, response)
        raise APIError.new(
          "Square API Error (#{response.code}): #{message}",
          status: response.code.to_i,
          response_body: body,
          errors: errors
        )
      end

      parsed
    end

    def decompress_body(response)
      body = response.body
      return "" if body.nil? || body.empty?

      case response["Content-Encoding"]
      when "gzip"
        begin
          Zlib::GzipReader.new(StringIO.new(body)).read
        rescue Zlib::Error, Zlib::GzipFile::Error
          body
        end
      when "deflate"
        begin
          Zlib::Inflate.inflate(body)
        rescue Zlib::Error
          body
        end
      else
        body
      end
    end

    def parse_json(body)
      return {} if body.nil? || body.empty?

      JSON.parse(body)
    rescue JSON::ParserError
      body
    end

    def extract_error_message(parsed, errors, response)
      if errors && !errors.empty?
        first = errors.first
        detail = first["detail"] || first["code"] if first.is_a?(Hash)
        return detail if detail && !detail.to_s.empty?
      end

      if parsed.is_a?(Hash)
        msg = parsed["message"] || parsed["error_description"] || parsed["error"] || parsed["detail"]
        return msg if msg && !msg.to_s.empty?
      end

      response.message.to_s
    end
  end
end
