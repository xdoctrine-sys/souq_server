# frozen_string_literal: true

module Souq
  class Current < ActiveSupport::CurrentAttributes
    attribute :listing_draft
    attribute :listing_update
    attribute :story_draft
    attribute :story_ttl_hours
    attribute :taxonomy_snapshot
  end
end
