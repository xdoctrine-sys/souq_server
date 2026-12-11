# frozen_string_literal: true

# Validated in a separate step so the listing table is never locked for a full
# scan while the constraints are added.
class ValidateSouqListingsFederation < ActiveRecord::Migration[8.1]
  def change
    validate_foreign_key :souq_listings, :souq_peers, column: :peer_id
    validate_check_constraint :souq_listings, name: 'souq_listing_origin'
    validate_check_constraint :souq_listings, name: 'souq_listing_remote_location_object'
  end
end
