# frozen_string_literal: true

module Souq
  module Search
    # Turns the `attr[...]` parameters of a search into SQL conditions on
    # `souq_listings.attribute_values` (design section 6.3).
    #
    # Every filtered attribute must be part of the effective schema of the
    # searched category, and every option must be one of its options: an
    # unknown filter is a 422, never silently ignored.
    #
    # - options: `attr[brand]=toyota`, or `attr[model][]=a&attr[model][]=b`
    #   (OR), matched with `@>` so the GIN index is used;
    # - booleans: `attr[furnished]=true`;
    # - numbers: `attr[year]=2019`, `attr[year][gte]=2018&attr[year][lte]=2020`;
    # - dates: `attr[available_on][gte]=2026-01-01` (ISO dates compare as text).
    #
    # The range expressions are written exactly like the expression indexes a
    # hot attribute may get, `((attribute_values->>'year')::numeric)`.
    class AttributeFilter
      OPTION_TYPES = %w(single_option multi_option).freeze
      NUMERIC_TYPES = %w(integer decimal).freeze
      RANGE_OPERATORS = { 'gte' => '>=', 'lte' => '<=', 'gt' => '>', 'lt' => '<' }.freeze
      NUMBER = /\A-?\d+(\.\d+)?\z/
      DATE = /\A\d{4}-\d{2}-\d{2}\z/

      attr_reader :conditions, :errors

      def initialize(schema, filters)
        @schema = schema
        @filters = filters
        @conditions = []
        @errors = {}
      end

      def call
        @filters.each do |code, value|
          entry = @schema.attribute(code)
          next error(code, 'is not part of the category schema') if entry.nil?

          build(entry, value)
        end
        self
      end

      private

      def build(entry, value)
        case entry[:data_type]
        when *OPTION_TYPES then option_condition(entry, value)
        when 'boolean' then boolean_condition(entry, value)
        when *NUMERIC_TYPES then range_condition(entry, value, NUMBER, '((souq_listings.attribute_values->>%s)::numeric)')
        when 'date' then range_condition(entry, value, DATE, '(souq_listings.attribute_values->>%s)')
        else error(entry[:code], 'is not filterable')
        end
      end

      def option_condition(entry, value)
        codes = Array(value)
        return error(entry[:code], 'must be an option code or a list of option codes') if codes.empty? || !codes.all?(String)

        known = entry[:options].pluck(:code)
        unknown = codes - known
        return error(entry[:code], "has unknown options: #{unknown.join(', ')}") if unknown.any?

        multi = entry[:data_type] == 'multi_option'
        alternatives = codes.uniq.map do |option|
          document = { entry[:code] => multi ? [option] : option }
          sanitize(['souq_listings.attribute_values @> ?::jsonb', document.to_json])
        end
        @conditions << "(#{alternatives.join(' OR ')})"
      end

      def boolean_condition(entry, value)
        return error(entry[:code], 'must be true or false') unless %w(true false).include?(value)

        @conditions << sanitize(['souq_listings.attribute_values @> ?::jsonb', { entry[:code] => value == 'true' }.to_json])
      end

      def range_condition(entry, value, pattern, expression)
        bounds = value.is_a?(Hash) ? value.transform_keys(&:to_s) : { 'eq' => value }
        column = format(expression, connection.quote(entry[:code]))

        bounds.each do |operator, bound|
          comparison = operator == 'eq' ? '=' : RANGE_OPERATORS[operator]
          next error(entry[:code], "has an unknown operator #{operator}") if comparison.nil?
          next error(entry[:code], 'has an invalid bound') unless bound.is_a?(String) && pattern.match?(bound)

          @conditions << sanitize(["#{column} #{comparison} #{cast(entry)}", bound])
        end
      end

      def cast(entry)
        NUMERIC_TYPES.include?(entry[:data_type]) ? '?::numeric' : '?'
      end

      def error(code, message)
        (@errors[code.to_s] ||= []) << message
      end

      def sanitize(fragment)
        Souq::Listing.sanitize_sql_array(fragment)
      end

      def connection
        Souq::Listing.connection
      end
    end
  end
end
