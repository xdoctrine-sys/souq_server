# frozen_string_literal: true

# Listings now run out after SOUQ_LISTING_TTL_DAYS (60 days, design question
# Q5) and their seller renews them. The listings published before that rule
# never got a date: they receive a full period counted from this migration,
# so nothing expires on the day of the deployment. A listing received from a
# peer server keeps the date its own server sent.
class BackfillSouqListingsExpiresAt < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  class Listing < ApplicationRecord
    self.table_name = 'souq_listings'
  end

  def up
    days = Integer(ENV.fetch('SOUQ_LISTING_TTL_DAYS', '60'))
    Listing.where(expires_at: nil, local: true).in_batches(of: 1_000) do |batch|
      batch.update_all(['expires_at = ?', Time.current + days.days])
    end
  end

  def down; end
end
