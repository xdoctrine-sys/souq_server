# frozen_string_literal: true

class AddStoryTtlHoursToSouqSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :souq_settings, :story_ttl_hours, :integer, null: false, default: 24

    # souq_settings holds a single row (souq_settings_singleton), so checking
    # it while the constraint is added costs nothing.
    safety_assured do
      add_check_constraint :souq_settings, 'story_ttl_hours BETWEEN 1 AND 720', name: 'souq_settings_story_ttl'
    end
  end
end
