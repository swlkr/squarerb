# frozen_string_literal: true

require_relative "square_rb/version"
require_relative "square_rb/error"
require_relative "square_rb/configuration"
require_relative "square_rb/http"
require_relative "square_rb/token"
require_relative "square_rb/oauth"
require_relative "square_rb/purchase"
require_relative "square_rb/purchase_resolver"
require_relative "square_rb/attribution"
require_relative "square_rb/metrics"
require_relative "square_rb/client"

module SquareRb
  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configuration=(config)
      @configuration = config
    end

    def configure
      yield(configuration)
    end

    def reset
      @configuration = Configuration.new
    end

    def configured?
      configuration.configured?
    end
  end
end
