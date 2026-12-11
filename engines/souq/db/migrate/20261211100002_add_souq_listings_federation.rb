# frozen_string_literal: true

# A remote listing (F2) belongs to the peer it was read from, and keeps the
# location sent by that peer: the codes of another country never match this
# server's souq_locations.
class AddSouqListingsFederation < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_column :souq_listings, :peer_id, :bigint
    add_column :souq_listings, :remote_location, :jsonb
    add_index :souq_listings, :peer_id, where: 'peer_id IS NOT NULL', algorithm: :concurrently
    add_foreign_key :souq_listings, :souq_peers, column: :peer_id, on_delete: :cascade, validate: false
    add_check_constraint :souq_listings, '(local AND peer_id IS NULL AND remote_location IS NULL) OR (NOT local AND peer_id IS NOT NULL)', name: 'souq_listing_origin', validate: false
    add_check_constraint :souq_listings, "remote_location IS NULL OR jsonb_typeof(remote_location) = 'object'", name: 'souq_listing_remote_location_object', validate: false
  end
end
