# frozen_string_literal: true

module Souq
  class Listing < ApplicationRecord
    enum :price_mode, { fixed: 0, negotiable: 1, on_request: 2, free: 3, none: 4 }, prefix: true, validate: true
    enum :price_period, { once: 0, day: 1, week: 2, month: 3, year: 4 }, prefix: true, validate: true
    enum :sale_mode, { classified: 0, auction: 1 }, prefix: true, validate: true
    enum :state, { active: 0, reserved: 1, sold: 2, expired: 3, hidden: 4 }, prefix: true, validate: true

    # States in which a listing is on sale, and therefore able to run out.
    EXPIRING_STATES = %w(active reserved).freeze

    # The state a reader is shown, as SQL: a listing still on sale whose
    # `expires_at` has passed reads as `expired` without any write. `sold`
    # and `hidden` never turn into `expired`.
    EFFECTIVE_STATE_SQL = <<~SQL.squish.freeze
      CASE WHEN souq_listings.state IN (0, 1) AND souq_listings.expires_at IS NOT NULL AND souq_listings.expires_at <= :now
      THEN 3 ELSE souq_listings.state END
    SQL

    belongs_to :status, class_name: '::Status'
    belongs_to :account, class_name: '::Account'
    belongs_to :category, optional: true
    belongs_to :location, optional: true
    belongs_to :peer, optional: true, inverse_of: :listings

    validates :status_id, uniqueness: true
    validates :title, presence: true, length: { in: 1..140 }
    validates :category_code, :published_at, presence: true
    validates :local, inclusion: { in: [true, false] }
    validates :price_minor, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 9_223_372_036_854_775_807 }, allow_nil: true
    validate :accepted_currency
    validate :object_attributes
    validate :consistent_price
    validate :consistent_status
    validate :local_category, on: :create

    scope :with_effective_state, lambda { |names, now: Time.current|
      where("#{EFFECTIVE_STATE_SQL} IN (:states)", now: now, states: Array(names).map { |name| states.fetch(name.to_s) })
    }

    # No job flips a listing to `expired`: the date decides, at read time.
    def lapsed?(now = Time.current)
      EXPIRING_STATES.include?(state) && expires_at.present? && expires_at <= now
    end

    def effective_state(now = Time.current)
      lapsed?(now) ? 'expired' : state
    end

    private

    # The values themselves are checked against the category schema by
    # Souq::ListingAttributesValidator in Souq::Listings::Input (T11b).
    def object_attributes
      errors.add(:attribute_values, 'must be an object') unless attribute_values.is_a?(Hash)
    end

    def consistent_price
      priced = price_mode_fixed? || price_mode_negotiable?
      if priced
        errors.add(:price_minor, 'is required') if price_minor.nil?
        errors.add(:currency, 'is required') if currency.nil?
      else
        errors.add(:price_minor, 'must be absent') unless price_minor.nil?
        errors.add(:currency, 'must be absent') unless currency.nil?
      end
      errors.add(:price_period, 'must be once without a priced mode') unless priced || price_period_once?
    end

    # A local listing uses the currencies of this server; a remote listing (F2)
    # keeps the currency of its country, among the supported ones.
    def accepted_currency
      return if currency.nil?

      accepted = local == false ? Configuration::EXPONENTS.keys : Souq.configuration.allowed_currencies
      errors.add(:currency, 'is not included in the list') unless accepted.include?(currency)
    end

    def consistent_status
      return unless status

      errors.add(:local, 'must match the status') unless local == status.local?
      errors.add(:peer, 'must be set for a remote listing only') if local == peer_id.present?
      errors.add(:remote_location, 'must be absent on a local listing') if local && !remote_location.nil?
      errors.add(:status, 'must be public or unlisted') unless status.public_visibility? || status.unlisted_visibility?
      errors.add(:status, 'must not be a reblog') if status.reblog?
      errors.add(:account, 'must own the status') unless account_id == status.account_id
    end

    def local_category
      return unless local

      errors.add(:category, 'must be active and listable') unless category&.active? && category.listable?
      errors.add(:category_code, 'must match category') unless category && category_code == category.code
    end
  end
end
