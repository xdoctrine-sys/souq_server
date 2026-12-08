# frozen_string_literal: true

# Serves the vendored admin assets of the engine (design 6.5) from the same
# origin as the admin pages, so they fit Mastodon's `'self'` CSP. Only the
# listed files can be read; nothing is compiled.
class Souq::Admin::AssetsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- static files, no session, no Mastodon filters
  # Rails refuses a JavaScript response to a non-XHR GET (cross-origin
  # script protection); these are static, public files, like /packs.
  skip_forgery_protection

  FILES = {
    'sortable.min.js' => 'text/javascript',
    'admin.js' => 'text/javascript',
    'admin.css' => 'text/css',
  }.freeze

  def show
    name = params[:file].to_s
    type = FILES[name]
    return head(404) if type.nil?

    path = Souq::Engine.root.join('public', 'souq-admin', name)
    response.headers['Cache-Control'] = 'public, max-age=300'
    send_file path, type: type, disposition: 'inline'
  end
end
