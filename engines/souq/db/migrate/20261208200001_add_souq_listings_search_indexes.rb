# frozen_string_literal: true

# T12 benchmark (design section 8.2): a search over many categories, or over
# none, must walk the listings in sort order instead of sorting every match.
# The leading columns are the sort keys only, so `state IN (...)` and a large
# category subtree stay cheap filters while the scan stops after one page.
class AddSouqListingsSearchIndexes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :souq_listings, [:published_at, :status_id],
              order: { published_at: :desc, status_id: :desc },
              name: 'index_souq_listings_recent', algorithm: :concurrently
    add_index :souq_listings, [:price_minor, :status_id],
              where: 'price_minor IS NOT NULL',
              name: 'index_souq_listings_price', algorithm: :concurrently
  end
end
