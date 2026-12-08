# frozen_string_literal: true

module Souq
  module Taxonomy
    # Validation of the `locations` section of a taxonomy document (design 3.5).
    #
    # A location is a tree of at most three levels: a root is a `region`, a
    # child is a `city` or an `area`. The parent must be declared in the same
    # document, exactly like a category, so the tree is complete on its own.
    module DocumentLocations
      LOCATION_KEYS = %w(code parent_code name_en name_ar kind position active).freeze
      LOCATION_KINDS = %w(region city area).freeze
      LOCATION_MAX_DEPTH = 2

      private

      def validate_locations
        locations = @raw.fetch('locations', [])
        return unless locations.is_a?(Array)

        locations.each_with_index do |location, index|
          path = "locations[#{index}]"
          next add_error(path, 'must be an object') unless location.is_a?(Hash)

          validate_keys(location, LOCATION_KEYS, path)
          validate_code(location['code'], "#{path}.code")
          validate_code(location['parent_code'], "#{path}.parent_code") unless location['parent_code'].nil?
          validate_labels(location, path)
          add_error("#{path}.kind", "must be one of #{LOCATION_KINDS.join(', ')}") unless LOCATION_KINDS.include?(location['kind'])
          validate_position(location['position'], "#{path}.position")
          validate_boolean(location['active'], "#{path}.active")
        end
        validate_unique(locations.filter_map { |location| location['code'] if location.is_a?(Hash) }, 'locations', 'code')
        validate_location_tree(locations) if section_readable?('locations')
      end

      def validate_location_tree(locations)
        by_code = locations.index_by { |location| location['code'] }
        locations.each do |location|
          path = "locations[#{location['code']}]"
          parent = location['parent_code']
          next add_error("#{path}.parent_code", 'is unknown in this document') if parent && !by_code.key?(parent)

          depth = resolve_depth(location, by_code)
          if depth == :cycle
            add_error(path, 'creates a cycle')
          elsif depth && depth > LOCATION_MAX_DEPTH
            add_error(path, "exceeds maximum depth #{LOCATION_MAX_DEPTH}")
          end
          add_error("#{path}.kind", parent.nil? ? 'must be region for a root' : 'must be city or area below a root') if (location['kind'] == 'region') != parent.nil?
        end
      end
    end
  end
end
