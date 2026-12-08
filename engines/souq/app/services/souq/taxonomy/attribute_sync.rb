# frozen_string_literal: true

module Souq
  module Taxonomy
    # Applies the `attributes` section of a taxonomy document: definitions,
    # their options and their category rules (design 3.4). It runs inside the
    # importer transaction, after the categories are written, and before the
    # importer replays the effective schema of every category.
    #
    # - definitions and options are matched by code; an absent one is
    #   deactivated, never deleted, because listings keep the codes they store;
    # - the rules of a listed definition are exactly the ones the document
    #   declares: a missing rule is created, a changed one updated, an
    #   undeclared one removed. The rules of a definition the document no longer
    #   lists are kept as they are: the definition is inactive, so they have no
    #   effect, and they come back if the definition is listed again.
    class AttributeSync
      DEFINITION_FIELDS = %w(name_en name_ar data_type unit min_value max_value max_length filter_widget searchable position active).freeze
      OPTION_FIELDS = %w(name_en name_ar position active).freeze
      RULE_FIELDS = %w(mode required position config condition).freeze

      def initialize(document, category_code_by_id)
        @document = document
        @category_code_by_id = category_code_by_id
        @definitions = AttributeDefinition.order(:id).lock.index_by(&:code)
        @definition_code_by_id = @definitions.values.to_h { |row| [row.id, row.code] }
        @options = AttributeOption.order(:id).lock.group_by(&:definition_id)
        @option_code_by_id = @options.values.flatten.to_h { |row| [row.id, row.code] }
        @rules = CategoryAttribute.order(:id).lock.group_by(&:definition_id)
      end

      def report
        [definition_section, option_section, rule_section]
      end

      # Categories are passed in once written so a rule can reach a category
      # the same import has just created.
      def apply!(categories_by_code)
        rows = write_definitions
        deactivate_absent_definitions
        ordered_entries.each do |entry|
          write_options(rows.fetch(entry['code']), entry, rows)
          write_rules(rows.fetch(entry['code']), entry, categories_by_code)
        end
      end

      private

      def definition_section
        created = []
        updated = []
        unchanged = []
        @document.attributes.each do |entry|
          row = @definitions[entry['code']]
          if row.nil?
            created << entry['code']
          elsif definition_changed?(row, entry)
            updated << entry['code']
          else
            unchanged << entry['code']
          end
        end
        desired = @document.attribute_codes.to_set
        deactivated = @definitions.values.select { |row| row.active? && !desired.include?(row.code) }.map(&:code)
        Report::Section.new(created: created, updated: updated, deactivated: deactivated, unchanged: unchanged)
      end

      # Options are reported as "attribute.option" because an option code is
      # only unique within its definition.
      def option_section
        created = []
        updated = []
        deactivated = []
        unchanged = []
        @document.attributes.each do |entry|
          existing = existing_options(entry['code']).index_by(&:code)
          entry['options'].each do |option|
            key = "#{entry['code']}.#{option['code']}"
            row = existing.delete(option['code'])
            if row.nil?
              created << key
            elsif option_changed?(row, option)
              updated << key
            else
              unchanged << key
            end
          end
          existing.each_value { |row| deactivated << "#{entry['code']}.#{row.code}" if row.active? }
        end
        Report::Section.new(created: created, updated: updated, deactivated: deactivated, unchanged: unchanged)
      end

      def rule_section
        added = []
        updated = []
        removed = []
        @document.attributes.each do |entry|
          existing = existing_rules(entry['code']).index_by { |rule| @category_code_by_id[rule.category_id] }
          entry['rules'].each do |rule|
            row = existing.delete(rule['category'])
            if row.nil?
              added << [rule['category'], entry['code']]
            elsif rule_changed?(row, rule)
              updated << [rule['category'], entry['code']]
            end
          end
          existing.each_key { |category| removed << [category, entry['code']] }
        end
        Report::Rules.new(added: added, updated: updated, removed: removed)
      end

      def existing_options(definition_code)
        row = @definitions[definition_code]
        row ? @options.fetch(row.id, []) : []
      end

      def existing_rules(definition_code)
        row = @definitions[definition_code]
        row ? @rules.fetch(row.id, []) : []
      end

      def definition_changed?(row, entry)
        @definition_code_by_id[row.depends_on_id] != entry['depends_on'] ||
          DEFINITION_FIELDS.any? { |field| row.public_send(field) != entry[field] }
      end

      def option_changed?(row, entry)
        @option_code_by_id[row.parent_option_id] != entry['parent_code'] ||
          OPTION_FIELDS.any? { |field| row.public_send(field) != entry[field] }
      end

      def rule_changed?(row, entry)
        RULE_FIELDS.any? { |field| row.public_send(field) != entry[field] }
      end

      # A definition another one depends on is written first so the dependent
      # one (and its options) can point to it.
      def ordered_entries
        @ordered_entries ||= @document.attributes.each_with_index.sort_by { |entry, index| [entry['depends_on'].nil? ? 0 : 1, index] }.map(&:first)
      end

      def write_definitions
        rows = {}
        ordered_entries.each do |entry|
          fields = DEFINITION_FIELDS.index_with { |field| entry[field] }
          fields['depends_on'] = entry['depends_on'] && rows.fetch(entry['depends_on'])
          row = @definitions[entry['code']]
          if row
            row.assign_attributes(fields)
            row.save! if row.changed?
          else
            row = AttributeDefinition.create!(fields.merge('code' => entry['code']))
          end
          rows[entry['code']] = row
        end
        rows
      end

      def deactivate_absent_definitions
        desired = @document.attribute_codes.to_set
        @definitions.each_value { |row| row.update!(active: false) if row.active? && !desired.include?(row.code) }
      end

      def write_options(definition, entry, rows)
        existing = @options.fetch(definition.id, []).index_by(&:code)
        pilot_options = entry['depends_on'] ? AttributeOption.where(definition: rows.fetch(entry['depends_on'])).index_by(&:code) : {}
        entry['options'].each do |option|
          fields = OPTION_FIELDS.index_with { |field| option[field] }
          fields['parent_option'] = option['parent_code'] && pilot_options.fetch(option['parent_code'])
          row = existing.delete(option['code'])
          if row
            row.assign_attributes(fields)
            row.save! if row.changed?
          else
            definition.options.create!(fields.merge('code' => option['code']))
          end
        end
        existing.each_value { |row| row.update!(active: false) if row.active? }
      end

      def write_rules(definition, entry, categories_by_code)
        existing = @rules.fetch(definition.id, []).index_by { |rule| @category_code_by_id[rule.category_id] }
        entry['rules'].each do |rule|
          fields = RULE_FIELDS.index_with { |field| rule[field] }
          row = existing.delete(rule['category'])
          if row
            row.assign_attributes(fields)
            row.save! if row.changed?
          else
            CategoryAttribute.create!(fields.merge('category' => categories_by_code.fetch(rule['category']), 'definition' => definition))
          end
        end
        existing.each_value(&:destroy!)
      end
    end
  end
end
