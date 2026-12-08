# frozen_string_literal: true

module Souq
  module Taxonomy
    # Validation of the `attributes` section of a taxonomy document (design 3.4).
    #
    # Each entry is one attribute definition with its options and the rules
    # that enable, override or disable it on a category. The checks mirror the
    # model and database constraints so a dry run refuses what the real import
    # would refuse; the effective schema of every category is then replayed by
    # the importer inside the transaction (Souq::Schema::Resolve).
    module DocumentAttributes
      ATTRIBUTE_KEYS = %w(code name_en name_ar data_type unit min_value max_value max_length depends_on filter_widget searchable position active options rules).freeze
      OPTION_KEYS = %w(code parent_code name_en name_ar position active).freeze
      RULE_KEYS = %w(category mode required position config condition).freeze
      DATA_TYPES = %w(single_option multi_option integer decimal boolean text date).freeze
      OPTION_TYPES = %w(single_option multi_option).freeze
      NUMERIC_TYPES = %w(integer decimal).freeze
      FILTER_WIDGETS = %w(select multi_select range toggle none).freeze
      RULE_MODES = %w(enable override disable).freeze
      RULE_CONFIG_KEYS = %w(allowed_option_codes min_value max_value max_length default_value filter_widget).freeze

      private

      def validate_attributes
        attributes = @raw.fetch('attributes', [])
        return unless attributes.is_a?(Array)

        attributes.each_with_index do |definition, index|
          path = "attributes[#{index}]"
          next add_error(path, 'must be an object') unless definition.is_a?(Hash)

          validate_definition(definition, path)
          validate_options(definition, path)
          validate_rules(definition, path)
        end
        validate_unique(attributes.filter_map { |definition| definition['code'] if definition.is_a?(Hash) }, 'attributes', 'code')
        validate_attribute_references(attributes) if section_readable?('attributes') && readable?('categories')
      end

      def validate_definition(definition, path)
        validate_keys(definition, ATTRIBUTE_KEYS, path)
        validate_code(definition['code'], "#{path}.code")
        validate_labels(definition, path)
        data_type = definition['data_type']
        add_error("#{path}.data_type", "must be one of #{DATA_TYPES.join(', ')}") unless DATA_TYPES.include?(data_type)
        add_error("#{path}.unit", 'must be a string or null') unless definition['unit'].nil? || definition['unit'].is_a?(String)
        validate_definition_bounds(definition, data_type, path)
        validate_code(definition['depends_on'], "#{path}.depends_on") unless definition['depends_on'].nil?
        add_error("#{path}.depends_on", 'cannot refer to itself') if !definition['depends_on'].nil? && definition['depends_on'] == definition['code']
        add_error("#{path}.depends_on", 'is only available for option types') if !definition['depends_on'].nil? && !OPTION_TYPES.include?(data_type)
        add_error("#{path}.filter_widget", "must be null or one of #{FILTER_WIDGETS.join(', ')}") unless definition['filter_widget'].nil? || FILTER_WIDGETS.include?(definition['filter_widget'])
        validate_boolean(definition['searchable'], "#{path}.searchable")
        validate_position(definition['position'], "#{path}.position")
        validate_boolean(definition['active'], "#{path}.active")
      end

      def validate_definition_bounds(definition, data_type, path)
        %w(min_value max_value).each do |key|
          value = definition[key]
          next if value.nil?

          add_error("#{path}.#{key}", 'must be a finite number') unless finite_number?(value)
          add_error("#{path}.#{key}", 'is only available for numeric types') unless NUMERIC_TYPES.include?(data_type)
        end
        min = definition['min_value']
        max = definition['max_value']
        add_error("#{path}.max_value", 'must be at least min_value') if finite_number?(min) && finite_number?(max) && min > max
        max_length = definition['max_length']
        return if max_length.nil?

        add_error("#{path}.max_length", 'must be a positive integer') unless max_length.is_a?(Integer) && max_length.positive?
        add_error("#{path}.max_length", 'is only available for text') unless data_type == 'text'
      end

      def validate_options(definition, path)
        options = definition['options']
        return add_error("#{path}.options", 'must be an array') unless options.is_a?(Array)

        add_error("#{path}.options", 'are only available for option types') if options.any? && !OPTION_TYPES.include?(definition['data_type'])
        options.each_with_index do |option, index|
          option_path = "#{path}.options[#{index}]"
          next add_error(option_path, 'must be an object') unless option.is_a?(Hash)

          validate_keys(option, OPTION_KEYS, option_path)
          validate_code(option['code'], "#{option_path}.code")
          validate_code(option['parent_code'], "#{option_path}.parent_code") unless option['parent_code'].nil?
          validate_labels(option, option_path)
          validate_position(option['position'], "#{option_path}.position")
          validate_boolean(option['active'], "#{option_path}.active")
        end
        validate_unique(options.filter_map { |option| option['code'] if option.is_a?(Hash) }, "#{path}.options", 'code')
      end

      def validate_rules(definition, path)
        rules = definition['rules']
        return add_error("#{path}.rules", 'must be an array') unless rules.is_a?(Array)

        rules.each_with_index do |rule, index|
          rule_path = "#{path}.rules[#{index}]"
          next add_error(rule_path, 'must be an object') unless rule.is_a?(Hash)

          validate_keys(rule, RULE_KEYS, rule_path)
          validate_code(rule['category'], "#{rule_path}.category")
          add_error("#{rule_path}.mode", "must be one of #{RULE_MODES.join(', ')}") unless RULE_MODES.include?(rule['mode'])
          validate_boolean(rule['required'], "#{rule_path}.required") unless rule['required'].nil?
          validate_position(rule['position'], "#{rule_path}.position") unless rule['position'].nil?
          validate_rule_config(rule['config'], "#{rule_path}.config")
          validate_rule_condition(rule['condition'], "#{rule_path}.condition")
          validate_disabled_rule(rule, rule_path) if rule['mode'] == 'disable'
        end
        validate_unique(rules.filter_map { |rule| rule['category'] if rule.is_a?(Hash) }, "#{path}.rules", 'category')
      end

      def validate_rule_config(config, path)
        return add_error(path, 'must be an object') unless config.is_a?(Hash)

        (config.keys - RULE_CONFIG_KEYS).each { |key| add_error(path, "contains unknown key #{key}") }
        add_error("#{path}.allowed_option_codes", 'must be an array of strings') if config.key?('allowed_option_codes') && !string_list?(config['allowed_option_codes'])
        add_error("#{path}.filter_widget", "must be one of #{FILTER_WIDGETS.join(', ')}") if config.key?('filter_widget') && !FILTER_WIDGETS.include?(config['filter_widget'])
      end

      def validate_rule_condition(condition, path)
        return if condition.nil?
        return if condition.is_a?(Hash) && condition.keys.sort == %w(attribute in) &&
                  condition['attribute'].is_a?(String) && string_list?(condition['in']) && condition['in'].any?

        add_error(path, 'must be null or contain only attribute (string) and in (non-empty array of strings)')
      end

      def validate_disabled_rule(rule, path)
        add_error(path, 'must leave required, position and condition null and config empty when disabled') unless
          rule['required'].nil? && rule['position'].nil? && rule['condition'].nil? && rule['config'] == {}
      end

      # Cross references, checked once every entry is well formed: a
      # dependency must name a single_option definition of the document that
      # does not itself depend on another one, a dependent option must name an
      # option of that definition, and a rule must name a category of the
      # document.
      def validate_attribute_references(attributes)
        by_code = attributes.index_by { |definition| definition['code'] }
        categories = category_codes_of(@raw['categories']).to_set
        attributes.each do |definition|
          path = "attributes[#{definition['code']}]"
          pilot = definition['depends_on'] && by_code[definition['depends_on']]
          validate_dependency(definition, pilot, path)
          validate_option_parents(definition, pilot, path)
          definition['rules'].each do |rule|
            add_error("#{path}.rules[#{rule['category']}].category", 'is unknown in this document') unless categories.include?(rule['category'])
          end
        end
      end

      def validate_dependency(definition, pilot, path)
        return if definition['depends_on'].nil?
        return add_error("#{path}.depends_on", 'is unknown in this document') if pilot.nil?

        add_error("#{path}.depends_on", 'must be a single_option definition') unless pilot['data_type'] == 'single_option'
        add_error("#{path}.depends_on", 'must not depend on another definition') unless pilot['depends_on'].nil?
      end

      def validate_option_parents(definition, pilot, path)
        pilot_codes = pilot ? pilot['options'].pluck('code').to_set : Set.new
        definition['options'].each do |option|
          option_path = "#{path}.options[#{option['code']}].parent_code"
          if definition['depends_on'].nil?
            add_error(option_path, 'must be null without depends_on') unless option['parent_code'].nil?
          elsif !pilot_codes.include?(option['parent_code'])
            add_error(option_path, "must name an option of #{definition['depends_on']}")
          end
        end
      end

      def finite_number?(value)
        (value.is_a?(Integer) || value.is_a?(Float)) && value.to_f.finite?
      end

      def string_list?(value)
        value.is_a?(Array) && value.all?(String)
      end
    end
  end
end
