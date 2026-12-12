# frozen_string_literal: true

class CreateSouqStories < ActiveRecord::Migration[8.1]
  def change
    create_table :souq_stories do |t|
      t.bigint :status_id, null: false
      t.bigint :account_id, null: false
      t.timestamps
      t.index :status_id, unique: true
      t.index [:account_id, :status_id], order: { status_id: :desc }, name: 'index_souq_stories_account_recent'
      t.foreign_key :statuses, on_delete: :cascade
      t.foreign_key :accounts, on_delete: :cascade
    end
  end
end
