# frozen_string_literal: true

require_relative "lib/square_rb/version"

Gem::Specification.new do |spec|
  spec.name          = "squarerb"
  spec.version       = SquareRb::VERSION
  spec.authors       = ["swlkr"]
  spec.summary       = "Zero-dependency Ruby client for Square OAuth, v2 API, and purchase attribution"
  spec.description   = "Zero-dependency Ruby client for Square OAuth2, v2 Locations/Payments/Orders APIs, split-tender purchase reconciliation, and metrics/attribution export."
  spec.homepage      = "https://github.com/swlkr/squarerb"
  spec.license       = "MIT"
  spec.required_ruby_version = ">= 3.0.0"

  spec.files         = Dir["lib/**/*.rb", "README.md", "LICENSE.md"]
  spec.require_paths = ["lib"]

  spec.add_dependency "bigdecimal"

  spec.add_development_dependency "minitest", ">= 5.0", "< 7.0"
  spec.add_development_dependency "rake", "~> 13.0"
end
