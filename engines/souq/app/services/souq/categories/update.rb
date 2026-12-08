# frozen_string_literal: true

module Souq
  module Categories
    # Edits the labels and flags of one category (design 6.4 PATCH). The code is
    # immutable and the place in the tree only changes through Move and Reorder,
    # so neither can be supplied here.
    class Update < Base
      FIELDS = %i(name_en name_ar description_en description_ar icon cover_url color hashtag hashtag_ar active listable).freeze

      def call(account:, category:, lock_version: nil, **attributes)
        category = normalize_reference(category)
        write(account: account) do
          unknown = attributes.keys - FIELDS
          raise(ValidationError, unknown.index_with { ['cannot be supplied'] }) if unknown.any?

          category = resolve(category)
          check_lock_version!(category, lock_version)
          before = category.attributes.slice(*FIELDS.map(&:to_s))
          category.assign_attributes(attributes)
          next unchanged(category) unless category.changed?

          after = category.attributes.slice(*category.changed)
          category.save!
          finish(category, action: action_for(category, before), before: before.slice(*after.keys), after: after)
        end
      end

      private

      def action_for(category, before)
        return 'update' if category.saved_changes.keys.sort != %w(active lock_version updated_at)

        before['active'] ? 'deactivate' : 'activate'
      end
    end
  end
end
