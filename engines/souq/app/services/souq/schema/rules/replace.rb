# frozen_string_literal: true

module Souq
  module Schema
    module Rules
      # Replaces every rule of one category in one write (design 6.4, PUT
      # categories/:id/attributes): a listed rule is created or updated, an
      # unlisted one removed. The category and its whole descendance are then
      # resolved once with the new rules; one issue anywhere rolls everything
      # back, and the warnings are returned.
      class Replace < Base
        RULE_KEYS = %w(definition mode required position config condition).freeze

        def call(account:, category:, rules:)
          write(account: account) do
            entry = resolve_category(category)
            desired = normalize_rules(rules)
            existing = Souq::CategoryAttribute.lock('FOR NO KEY UPDATE').where(category_id: entry[:id]).includes(:definition).index_by { |rule| rule.definition.code }
            before = existing.transform_values { |rule| snapshot_of(rule) }
            changed = false

            desired.each do |code, values|
              rule = existing.delete(code) || Souq::CategoryAttribute.new(category_id: entry[:id], definition: resolve_definition(code))
              rule.assign_attributes(values)
              next unless rule.new_record? || rule.changed?

              rule.save!
              changed = true
            end
            existing.each_value do |rule|
              rule.destroy!
              changed = true
            end

            after = Souq::CategoryAttribute.where(category_id: entry[:id]).includes(:definition).to_h { |rule| [rule.definition.code, snapshot_of(rule)] }
            {
              category_id: entry[:id], category_code: entry[:code], definition_code: nil,
              target_type: 'Souq::Category', rule_id: entry[:id],
              changed: changed, action: 'update', before: before, after: after
            }
          end
        end

        private

        def normalize_rules(rules)
          raise ValidationError, { rules: ['must be an array'] } unless rules.is_a?(Array)

          rules.each_with_index.with_object({}) do |(rule, index), hash|
            raise ValidationError, { "rules[#{index}]" => ['must be an object'] } unless rule.is_a?(Hash)

            rule = rule.to_h { |key, value| [key.to_s, value] }
            unknown = rule.keys - RULE_KEYS
            raise ValidationError, { "rules[#{index}]" => ["has unknown keys #{unknown.join(', ')}"] } if unknown.any?

            code = rule['definition'].to_s
            raise ValidationError, { "rules[#{index}].definition" => ['is duplicated'] } if hash.key?(code)

            hash[code] = {
              mode: rule['mode'], required: rule['required'], position: rule['position'],
              config: normalize_config(rule['config']), condition: normalize_condition(rule['condition'])
            }
          end
        end
      end
    end
  end
end
