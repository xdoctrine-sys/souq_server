# frozen_string_literal: true

# Audit TR-04.1: every public timeline, profile and home feed read leaves
# out the listings a moderator hid (Souq::StatusExtension), with
# `NOT IN (SELECT status_id FROM souq_listings WHERE state = 4)`. Without an
# index on the state, that subquery walked a large index on every read.
# Hidden listings are few, so a partial index holds just them and the
# subquery reads a handful of pages.
#
# Measured on 300,000 listings, 300 of them hidden (PostgreSQL 16): public
# timeline page 11.2 ms -> 0.19 ms, 2,331 -> 296 buffers.
class AddSouqListingsHiddenIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :souq_listings, :status_id,
              where: 'state = 4',
              name: 'index_souq_listings_hidden', algorithm: :concurrently
  end
end
