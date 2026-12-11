# frozen_string_literal: true

module Souq
  module Federation
    # Reads the `souqListing` object of a Note fetched from a peer (F2, design
    # section 10.2) into the columns of a remote Souq::Listing.
    #
    # The payload comes from another server: every value is checked for type
    # and size, and anything malformed rejects the whole listing (Invalid)
    # instead of storing part of it. Values are not checked against this
    # server's attribute schema: the peer validated them against its own.
    class RemoteListing
      class Invalid < StandardError; end

      CODE = /\A[a-z0-9_]{1,64}\z/
      COUNTRY = /\A[A-Z]{2}\z/
      MAX_ATTRIBUTES = 50
      MAX_STRING = 255
      MAX_NAME = 140

      def self.call(payload, peer:)
        new(payload, peer: peer).call
      end

      def initialize(payload, peer:)
        @payload = payload
        @peer = peer
      end

      def call
        raise Invalid, 'listing must be an object' unless @payload.is_a?(Hash)

        code = string!(@payload['category'], 'category')
        raise Invalid, 'category is not a code' unless CODE.match?(code)

        category = Souq::Category.find_by(code: code, active: true)
        {
          category_code: code,
          category_id: category&.id,
          title: title,
          **price,
          location_id: nil,
          remote_location: location,
          attribute_values: attribute_values,
          state: state,
          expires_at: expires_at,
          remote_payload_version: taxonomy_version,
        }
      end

      private

      def title
        value = string!(@payload['title'], 'title').strip
        raise Invalid, 'title must be 1 to 140 characters' unless value.length.between?(1, 140)

        value
      end

      def price
        price = @payload['price']
        raise Invalid, 'price must be an object' unless price.is_a?(Hash)

        mode = price['mode']
        raise Invalid, 'price mode is unknown' unless Souq::Listing.price_modes.key?(mode)

        period = price['period'] || 'once'
        raise Invalid, 'price period is unknown' unless Souq::Listing.price_periods.key?(period)

        return { price_mode: mode, price_minor: nil, currency: nil, price_period: 'once' } unless %w(fixed negotiable).include?(mode)

        currency = price['currency']
        raise Invalid, 'currency is not supported' unless Configuration::EXPONENTS.key?(currency)

        { price_mode: mode, price_minor: Souq::Money.to_minor(price['amount'], currency: currency), currency: currency, price_period: period }
      rescue ArgumentError => e
        raise Invalid, "price amount is invalid: #{e.message}"
      end

      # The country falls back to the peer's: a location without a country
      # still belongs to the server that sent it.
      def location
        value = @payload['location']
        return { 'country' => @peer.country_code } if value.nil?
        raise Invalid, 'location must be an object' unless value.is_a?(Hash)

        country = value['country'] || @peer.country_code
        raise Invalid, 'location country is invalid' unless country.is_a?(String) && COUNTRY.match?(country)

        result = { 'country' => country }
        if value['code'].present?
          raise Invalid, 'location code is invalid' unless value['code'].is_a?(String) && CODE.match?(value['code'])

          result['code'] = value['code']
          result['name_en'] = name(value['nameEn'], 'location nameEn')
          result['name_ar'] = name(value['nameAr'], 'location nameAr')
        end
        result
      end

      def attribute_values
        list = @payload['attributes'] || []
        raise Invalid, 'attributes must be a list' unless list.is_a?(Array)
        raise Invalid, 'too many attributes' if list.size > MAX_ATTRIBUTES

        list.each_with_object({}) do |item, values|
          raise Invalid, 'attribute must be an object' unless item.is_a?(Hash)

          code = item['code']
          raise Invalid, 'attribute code is invalid' unless code.is_a?(String) && CODE.match?(code)
          raise Invalid, "attribute #{code} is repeated" if values.key?(code)

          values[code] = attribute_value(item['value'], code)
        end
      end

      def attribute_value(value, code)
        case value
        when String
          raise Invalid, "attribute #{code} is too long" if value.length > MAX_STRING

          value
        when Integer, Float, true, false then value
        when Array
          raise Invalid, "attribute #{code} has too many values" if value.size > MAX_ATTRIBUTES
          raise Invalid, "attribute #{code} must be a list of codes" unless value.all? { |item| item.is_a?(String) && item.length <= MAX_STRING }

          value
        else
          raise Invalid, "attribute #{code} has an unsupported value"
        end
      end

      def state
        value = @payload['state']
        raise Invalid, 'state is unknown' unless Souq::Listing.states.key?(value)

        value
      end

      def expires_at
        value = @payload['expiresAt']
        return if value.nil?

        Time.iso8601(string!(value, 'expiresAt'))
      rescue ArgumentError
        raise Invalid, 'expiresAt is not an ISO 8601 date'
      end

      def taxonomy_version
        value = @payload['taxonomyVersion']
        value.is_a?(Integer) && value.between?(0, 2_147_483_647) ? value : nil
      end

      def name(value, field)
        return if value.nil?

        string!(value, field).strip.first(MAX_NAME)
      end

      def string!(value, field)
        raise Invalid, "#{field} must be a string" unless value.is_a?(String)

        value
      end
    end
  end
end
