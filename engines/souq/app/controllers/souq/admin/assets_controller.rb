# frozen_string_literal: true

# Serves the vendored admin assets of the engine (design 6.5) from the same
# origin as the admin pages, so they fit Mastodon's `'self'` CSP. Only the
# listed files can be read; nothing is compiled.
class Souq::Admin::AssetsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- static files, no session, no Mastodon filters
  # Rails refuses a JavaScript response to a non-XHR GET (cross-origin
  # script protection); these are static, public files, like /packs.
  skip_forgery_protection

  # Served name => [file in public/souq-admin, content type]. SortableJS is
  # kept byte for byte as published, under a non-JS extension so the upstream
  # JS lint and formatter leave the vendored file alone.
  FILES = {
    'sortable.min.js' => ['sortable-1.15.7.min.js.vendor', 'text/javascript'],
    'admin.js' => ['admin.js', 'text/javascript'],
    'admin.css' => ['admin.css', 'text/css'],
  }.freeze

  def show
    name = params[:file].to_s
    file, type = FILES[name]
    return head(404) if file.nil?

    path = Souq::Engine.root.join('public', 'souq-admin', file)
    response.headers['Cache-Control'] = 'public, max-age=300'
    send_file path, type: type, disposition: 'inline'
  end
end
