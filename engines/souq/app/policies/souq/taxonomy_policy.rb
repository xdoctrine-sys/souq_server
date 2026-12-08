# frozen_string_literal: true

module Souq
  # Authorization of the SOUQ admin API and pages (design section 6.4). It
  # reuses Mastodon's existing `manage_taxonomies` permission, already used for
  # hashtags, so no UserRole change is needed.
  class TaxonomyPolicy < ApplicationPolicy
    def manage?
      role.can?(:manage_taxonomies)
    end
  end
end
