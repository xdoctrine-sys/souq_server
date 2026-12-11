# frozen_string_literal: true

# Known SUQ country servers whose listings are read back from their origin
# (F2, design section 10.2). Only a status from an active peer triggers a
# fetch; every other server stays an ordinary Mastodon server.
class CreateSouqPeers < ActiveRecord::Migration[8.1]
  def change
    create_table :souq_peers do |t|
      t.string :domain, null: false
      t.column :country_code, 'char(2)', null: false
      t.column :currency, 'char(3)', null: false
      t.boolean :active, null: false, default: true
      t.timestamps
      t.index :domain, unique: true
      t.check_constraint 'domain = lower(domain) AND char_length(domain) BETWEEN 1 AND 253', name: 'souq_peer_domain'
      t.check_constraint "country_code ~ '^[A-Z]{2}$'", name: 'souq_peer_country_code'
      t.check_constraint "currency ~ '^[A-Z]{3}$'", name: 'souq_peer_currency'
    end
  end
end
