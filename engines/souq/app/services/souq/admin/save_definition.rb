# frozen_string_literal: true

module Souq
  module Admin
    # Creates or edits an attribute definition (design 6.4). A definition is
    # never deleted: `active: false` retires it. Every category schema is then
    # replayed, so a change that would break one (for example a type change
    # under a rule that restricts options) is refused as a whole.
    class SaveDefinition < Write
      FIELDS = %w(code name_en name_ar data_type unit min_value max_value max_length depends_on filter_widget searchable position active).freeze

      def call(account:, attributes:, definition: nil)
        attributes = attributes.to_h { |key, value| [key.to_s, value] }
        write(account: account) do
          unknown_keys!(attributes, FIELDS)
          row = definition ? find(definition) : AttributeDefinition.new
          before = row.persisted? ? snapshot(row) : nil
          if attributes.key?('depends_on')
            pilot = attributes.delete('depends_on')
            row.depends_on = pilot.nil? ? nil : find(pilot)
          end
          row.assign_attributes(attributes)
          next { definition: row, changed: false } if row.persisted? && !row.changed?

          row.save!
          Souq::Schema::Validate.all!
          version = record!(action: before ? 'update' : 'create', target: row, before: before, after: snapshot(row))
          { definition: row, changed: true, taxonomy_version: version }
        end
      end

      private

      def find(reference)
        scope = AttributeDefinition.lock('FOR NO KEY UPDATE')
        row = reference.to_s.match?(/\A\d+\z/) ? scope.find_by(id: reference) : scope.find_by(code: reference.to_s)
        row || raise(ActiveRecord::RecordNotFound, 'attribute definition not found')
      end

      def snapshot(row)
        row.attributes.slice(*FIELDS).merge('depends_on' => row.depends_on&.code, 'min_value' => row.min_value&.to_s, 'max_value' => row.max_value&.to_s)
      end
    end
  end
end
