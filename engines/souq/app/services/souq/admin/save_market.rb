# frozen_string_literal: true

module Souq
  module Admin
    # Creates or edits a market (design 6.4). A market is never deleted:
    # `active: false` retires it.
    class SaveMarket < Write
      FIELDS = %w(code name_en name_ar description_en description_ar icon cover_url color position active).freeze

      def call(account:, attributes:, market: nil)
        attributes = attributes.to_h { |key, value| [key.to_s, value] }
        write(account: account) do
          unknown_keys!(attributes, FIELDS)
          row = market ? self.class.find(market) : Market.new
          before = row.persisted? ? row.attributes.slice(*FIELDS) : nil
          row.assign_attributes(attributes)
          next { market: row, changed: false } if row.persisted? && !row.changed?

          row.save!
          version = record!(action: before ? 'update' : 'create', target: row, before: before, after: row.attributes.slice(*FIELDS))
          { market: row, changed: true, taxonomy_version: version }
        end
      end

      def self.find(reference)
        row = reference.to_s.match?(/\A\d+\z/) ? Market.find_by(id: reference) : Market.find_by(code: reference.to_s)
        row || raise(ActiveRecord::RecordNotFound, 'market not found')
      end
    end
  end
end
