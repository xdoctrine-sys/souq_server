# frozen_string_literal: true

module Souq
  # A known SUQ country server (F2, design section 10.2). Its listings are read
  # back from their origin and can be searched with `scope=gulf`.
  #
  # The list is small and changes rarely (semi-static, managed with the
  # `souq:peers:*` tasks), so the active domains are kept in memory for a short
  # while: every remote status asks whether its server is a peer, and that
  # question must not cost one query per incoming status.
  class Peer < ApplicationRecord
    CACHE_TTL = 60.seconds

    has_many :listings, class_name: 'Souq::Listing', inverse_of: :peer, dependent: nil

    normalizes :domain, with: ->(value) { value.to_s.strip.downcase }
    normalizes :country_code, :currency, with: ->(value) { value.to_s.strip.upcase }

    validates :domain, presence: true, uniqueness: true, length: { maximum: 253 }, domain: true
    validates :country_code, format: { with: /\A[A-Z]{2}\z/ }
    validates :currency, inclusion: { in: Configuration::EXPONENTS.keys }

    scope :active, -> { where(active: true) }

    after_commit { self.class.reset_cache! }

    class << self
      # The active peer of a remote domain, or nil. Reads a cached map of the
      # active peers; the record itself is loaded only for a peer domain.
      def for_domain(domain)
        return if domain.blank?

        id = active_domains[domain.to_s.downcase]
        id && active.find_by(id: id)
      end

      def peer_domain?(domain)
        domain.present? && active_domains.key?(domain.to_s.downcase)
      end

      def reset_cache!
        @active_domains = nil
      end

      private

      def active_domains
        cached = @active_domains
        return cached[:map] if cached && cached[:at] > CACHE_TTL.ago

        map = active.pluck(:domain, :id).to_h.freeze
        @active_domains = { map: map, at: Time.current }
        map
      end
    end
  end
end
