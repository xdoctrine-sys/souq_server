# frozen_string_literal: true

module Souq
  class Configuration
    EXPONENTS = { 'QAR' => 2, 'SAR' => 2, 'AED' => 2, 'KWD' => 3, 'BHD' => 3, 'OMR' => 3 }.freeze

    attr_reader :country_code, :default_currency, :allowed_currencies, :social_feed_enabled, :listing_ttl_days

    def initialize(environment = ENV)
      @country_code = environment.fetch('SOUQ_COUNTRY_CODE', 'QA')
      @default_currency = environment.fetch('SOUQ_DEFAULT_CURRENCY', 'QAR')
      @allowed_currencies = environment.fetch('SOUQ_ALLOWED_CURRENCIES', 'QAR').split(',', -1).map { |code| code.strip.freeze }.uniq.freeze
      raise ArgumentError, 'SOUQ_COUNTRY_CODE must be two uppercase ASCII letters' unless /\A[A-Z]{2}\z/.match?(@country_code)
      raise ArgumentError, 'SOUQ_ALLOWED_CURRENCIES must contain supported currency codes' if @allowed_currencies.empty? || (@allowed_currencies - EXPONENTS.keys).any?
      raise ArgumentError, 'SOUQ_DEFAULT_CURRENCY must be allowed' unless @allowed_currencies.include?(@default_currency)

      # The Discussions feed of markets and categories (T16, design section
      # 7.4). On unless SOUQ_SOCIAL_FEED_ENABLED=false.
      social_feed = environment.fetch('SOUQ_SOCIAL_FEED_ENABLED', 'true')
      raise ArgumentError, 'SOUQ_SOCIAL_FEED_ENABLED must be true or false' unless %w(true false).include?(social_feed)

      @social_feed_enabled = social_feed == 'true'

      # How long a listing stays on sale before it expires (design question
      # Q5: 60 days, renewable by the seller).
      ttl = environment.fetch('SOUQ_LISTING_TTL_DAYS', '60')
      raise ArgumentError, 'SOUQ_LISTING_TTL_DAYS must be a whole number of days between 1 and 3650' unless /\A[1-9]\d{0,3}\z/.match?(ttl) && ttl.to_i <= 3650

      @listing_ttl_days = ttl.to_i

      @country_code.freeze
      @default_currency.freeze
      freeze
    end
  end

  def self.configuration
    @configuration ||= Configuration.new
  end
end
