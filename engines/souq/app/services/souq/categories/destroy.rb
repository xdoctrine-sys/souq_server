# frozen_string_literal: true

module Souq
  module Categories
    # Deletes an empty category (design 3.3, 6.4). A category that still has
    # children or listings is never deleted: the caller gets a ConflictError
    # with the reason and should deactivate it instead. Its market links and
    # its own attribute rules go with it; they are recorded in the audit line.
    class Destroy < Base
      def call(account:, category:, lock_version: nil)
        category = normalize_reference(category)
        write(account: account) do
          category = resolve(category)
          check_lock_version!(category, lock_version)
          raise ConflictError, 'category has child categories; deactivate it instead' if @rows.any? { |row| row.parent_id == category.id }
          raise ConflictError, 'category has listings; deactivate it instead' if Listing.exists?(category_id: category.id)

          before = category.attributes.except('created_at', 'updated_at').merge(
            'markets' => category.markets.pluck(:code),
            'rules' => CategoryAttribute.where(category_id: category.id).joins(:definition).pluck('souq_attribute_definitions.code')
          )
          CategoryAttribute.where(category_id: category.id).delete_all
          category.market_categories.delete_all
          category.destroy!
          renumber(siblings(category.parent_id, excluding: category.id))
          finish(category, action: 'delete', before: before, after: {})
        end
      end
    end
  end
end
