# frozen_string_literal: true

module Souq
  module REST
    # Serializes a Souq::Listing inside the `souq_listing` field of a status,
    # following SOUQ_CATEGORIES_DESIGN.md section 7.1. Category and location
    # labels come from the in-memory taxonomy snapshot, never from a query.
    class ListingSerializer < ActiveModel::Serializer
      attribute :id
      attribute :title
      attribute :category
      attribute :price
      attribute :location
      # `attributes` is also an ActiveModel::Serializer method, so the value is
      # provided by a block instead of naming a method after it. It is a list
      # of `{ code, value }` in schema order (design section 7.1), so masto.js
      # keeps the codes intact on the Elk side.
      attribute :attributes do
        attribute_list
      end
      attribute :state
      attribute :expires_at
      attribute :taxonomy_version

      def id
        object.id.to_s
      end

      def category
        entry = Souq::TaxonomyCache.category(object.category_code)
        return if entry.nil?

        { code: entry[:code], name_en: entry[:name_en], name_ar: entry[:name_ar], path: entry[:path] }
      end

      def price
        { mode: object.price_mode, amount: amount, minor: object.price_minor, currency: object.currency, period: object.price_period }
      end

      # A remote listing (F2) keeps the location sent by its peer, with the
      # country, since its codes are not in this server's taxonomy.
      def location
        return remote_location if object.remote_location

        entry = Souq::TaxonomyCache.location_by_id(object.location_id)
        return if entry.nil?

        { code: entry[:code], name_en: entry[:name_en], name_ar: entry[:name_ar] }
      end

      def state
        object.effective_state
      end

      def expires_at
        object.expires_at&.iso8601
      end

      def taxonomy_version
        Souq::TaxonomyCache.version
      end

      private

      def remote_location
        value = object.remote_location
        return if value['code'].blank?

        { code: value['code'], name_en: value['name_en'], name_ar: value['name_ar'], country: value['country'] }
      end

      def attribute_list
        values = object.attribute_values
        return [] if values.blank?

        order = Souq::TaxonomyCache.schema(object.category_code)&.codes || []
        codes = (order & values.keys) + (values.keys - order)
        codes.map { |code| { code: code, value: values[code] } }
      end

      def amount
        return if object.price_minor.nil? || object.currency.nil?

        Souq::Money.to_decimal(object.price_minor, currency: object.currency)
      end
    end
  end
end
