# frozen_string_literal: true

module Souq
  module Federation
    # The `souq:listing` object of a Note (design section 10.1). Keys are
    # written in snake case; Mastodon's ActivityPub adapter turns them into
    # camel case (`nameEn`, `taxonomyVersion`), and RemoteListing reads that
    # form.
    #
    # Only stable codes travel: the category code, the location code with the
    # country of this server, the attribute codes and values. Labels of the
    # category and of the attribute options are not sent: each server reads
    # them in its own taxonomy. The location names are sent because the codes
    # of another country are unknown to the receiver.
    class ListingPayload
      def self.call(listing)
        new(listing).call
      end

      def initialize(listing)
        @listing = listing
      end

      def call
        {
          category: @listing.category_code,
          title: @listing.title,
          price: price,
          location: location,
          attributes: attribute_list,
          state: @listing.state,
          expires_at: @listing.expires_at&.utc&.iso8601,
          taxonomy_version: Souq::TaxonomyCache.version,
        }
      end

      private

      def price
        amount = Souq::Money.to_decimal(@listing.price_minor, currency: @listing.currency) if @listing.price_minor && @listing.currency
        { mode: @listing.price_mode, amount: amount, currency: @listing.currency, period: @listing.price_period }
      end

      def location
        entry = Souq::TaxonomyCache.location_by_id(@listing.location_id)
        base = { country: Souq.configuration.country_code }
        return base if entry.nil?

        base.merge(code: entry[:code], name_en: entry[:name_en], name_ar: entry[:name_ar])
      end

      def attribute_list
        values = @listing.attribute_values
        return [] if values.blank?

        order = Souq::TaxonomyCache.schema(@listing.category_code)&.codes || []
        codes = (order & values.keys) + (values.keys - order)
        codes.map { |code| { code: code, value: values[code] } }
      end
    end
  end
end
