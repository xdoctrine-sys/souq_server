# frozen_string_literal: true

require 'rails_helper'
require_relative '../../support/taxonomy'

# T8: the vendored admin assets are served from the same origin, and only the
# listed files can be read.
RSpec.describe 'SOUQ admin assets', type: :request do
  it 'serves only the listed assets' do
    get '/admin/souq/assets/sortable.min.js'
    expect(response).to have_http_status(200)
    expect(response.media_type).to eq('text/javascript')
    expect(response.body).to start_with('/*! Sortable 1.15.7 - MIT')

    get '/admin/souq/assets/admin.css'
    expect(response.media_type).to eq('text/css')

    get '/admin/souq/assets/README.js'
    expect(response).to have_http_status(404)
  end
end
