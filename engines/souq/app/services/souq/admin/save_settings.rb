# frozen_string_literal: true

module Souq
  module Admin
    # Edits the SUQ settings that are not part of the taxonomy (today the
    # Stories duration). One audit line per change; the taxonomy version does
    # not move.
    class SaveSettings < Write
      FIELDS = %w(story_ttl_hours).freeze

      def call(account:, attributes:)
        attributes = attributes.to_h { |key, value| [key.to_s, value] }
        write(account: account) do
          unknown_keys!(attributes, FIELDS)
          row = Souq::Setting.lock.find_by(id: 1) || Souq::Setting.new(id: 1)
          before = row.persisted? ? row.attributes.slice(*FIELDS) : nil
          row.assign_attributes(attributes)
          next { setting: row, changed: false } if row.persisted? && !row.changed?

          row.save!
          record!(action: 'update', target: row, before: before, after: row.attributes.slice(*FIELDS), bump: false)
          @transaction.after_commit { Souq::Current.story_ttl_hours = nil }
          { setting: row, changed: true }
        end
      end

      def self.present(row)
        { story_ttl_hours: row&.story_ttl_hours || Souq::Story::DEFAULT_TTL_HOURS }
      end
    end
  end
end
