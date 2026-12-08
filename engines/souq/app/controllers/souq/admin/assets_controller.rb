# frozen_string_literal: true

# Serves the vendored admin assets of the engine (design 6.5) from the same
# origin as the admin pages, so they fit Mastodon's `'self'` CSP. One action
# per file and no file name taken from the request: nothing else under the
# engine can be read through this controller.
class Souq::Admin::AssetsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- static files, no session, no Mastodon filters
  # Rails refuses a JavaScript response to a non-XHR GET (cross-origin
  # script protection); these are static, public files, like /packs.
  skip_forgery_protection

  DIRECTORY = Souq::Engine.root.join('public', 'souq-admin').freeze

  # SortableJS is kept byte for byte as published, under a non-JS extension
  # so the upstream JS lint and formatter leave the vendored file alone.
  def sortable
    serve('sortable-1.15.7.min.js.vendor', 'text/javascript')
  end

  def script
    serve('admin.js', 'text/javascript')
  end

  def stylesheet
    serve('admin.css', 'text/css')
  end

  private

  def serve(file, type)
    response.headers['Cache-Control'] = 'public, max-age=300'
    send_file DIRECTORY.join(file), type: type, disposition: 'inline'
  end
end
