# frozen_string_literal: true

module Souq
  module Admin
    # Creates or edits an option of one attribute definition (design 6.4). An
    # option is never deleted, because listings keep the codes they store:
    # `active: false` retires it, after checking that no category rule still
    # restricts the definition to it.
    class SaveOption < Write
      FIELDS = %w(code parent_code name_en name_ar position active).freeze

      def call(account:, definition:, attributes:, option: nil)
        attributes = attributes.to_h { |key, value| [key.to_s, value] }
        write(account: account) do
          unknown_keys!(attributes, FIELDS)
          definition_row = find_definition(definition)
          row = option ? find_option(definition_row, option) : definition_row.options.build
          before = row.persisted? ? snapshot(row) : nil
          if attributes.key?('parent_code')
            parent = attributes.delete('parent_code')
            row.parent_option = parent.nil? ? nil : find_option(definition_row.depends_on || raise(ValidationError, { parent_code: ['requires a dependent definition'] }), parent)
          end
          row.assign_attributes(attributes)
          next { option: row, changed: false } if row.persisted? && !row.changed?

          row.save!
          Souq::Schema::Validate.all!
          version = record!(action: before ? 'update' : 'create', target: row, before: before, after: snapshot(row))
          { option: row, changed: true, taxonomy_version: version }
        end
      end

      private

      def find_definition(reference)
        row = reference.to_s.match?(/\A\d+\z/) ? AttributeDefinition.find_by(id: reference) : AttributeDefinition.find_by(code: reference.to_s)
        row || raise(ActiveRecord::RecordNotFound, 'attribute definition not found')
      end

      def find_option(definition, reference)
        scope = AttributeOption.lock('FOR NO KEY UPDATE').where(definition_id: definition.id)
        row = reference.to_s.match?(/\A\d+\z/) ? scope.find_by(id: reference) : scope.find_by(code: reference.to_s)
        row || raise(ActiveRecord::RecordNotFound, 'attribute option not found')
      end

      def snapshot(row)
        row.attributes.slice('code', 'name_en', 'name_ar', 'position', 'active').merge('parent_code' => row.parent_option&.code)
      end
    end
  end
end
