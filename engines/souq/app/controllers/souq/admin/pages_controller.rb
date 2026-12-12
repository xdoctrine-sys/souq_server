# frozen_string_literal: true

# SOUQ admin pages (design 6.5): server-rendered shells inside Mastodon's
# admin layout. The tree and the forms are drawn by `admin.js`, which calls the
# admin API (T7) with the session and the CSRF token. Access is the same as the
# API: Mastodon's `manage_taxonomies` permission.
class Souq::Admin::PagesController < Admin::BaseController
  PAGES = %w(categories attributes markets settings).freeze

  # Pundit finds the policy through `policy_class`.
  module Target
    def self.policy_class
      Souq::TaxonomyPolicy
    end
  end

  # The engine is isolated, so its controllers resolve URLs with the engine
  # routes. The admin layout (sidebar, navigation) needs the application
  # routes, so these pages render with them.
  def self._routes
    Rails.application.routes
  end
  include Rails.application.routes.url_helpers

  before_action { authorize Target, :manage? }

  helper_method :souq_page

  def categories
    render_page('categories')
  end

  def attributes
    render_page('attributes')
  end

  def markets
    render_page('markets')
  end

  def settings
    render_page('settings')
  end

  private

  def render_page(name)
    @souq_page = name
    render 'souq/admin/pages/show'
  end

  attr_reader :souq_page
end
