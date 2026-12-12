# frozen_string_literal: true

require 'rails_helper'

# The Stories duration (ben, 2026-12-12): an admin setting behind
# `manage_taxonomies`, audited, outside the taxonomy version.
RSpec.describe 'SUQ admin settings', type: :request do
  include_context 'with API authentication', user_fabricator: :admin_user, oauth_scopes: 'admin:read admin:write'

  it 'answers 24 hours until the setting is saved' do
    get '/api/v1/souq/admin/settings', headers: headers

    expect(response).to have_http_status(200)
    expect(response.parsed_body).to eq('settings' => { 'story_ttl_hours' => 24 })
  end

  it 'saves the Stories duration with one audit line, without moving the taxonomy version' do
    Souq::Setting.create!(id: 1, taxonomy_version: 7)

    expect do
      patch '/api/v1/souq/admin/settings', params: { story_ttl_hours: 48 }, headers: headers, as: :json
    end.to change(Souq::AuditLog, :count).by(1)

    expect(response).to have_http_status(200)
    expect(response.parsed_body).to include('changed' => true, 'settings' => { 'story_ttl_hours' => 48 })
    expect(Souq::Setting.find(1)).to have_attributes(story_ttl_hours: 48, taxonomy_version: 7)
    expect(Souq::AuditLog.order(:id).last).to have_attributes(action: 'update', target_type: 'Souq::Setting', account_id: user.account.id)
  end

  it 'creates the settings row when it is missing' do
    patch '/api/v1/souq/admin/settings', params: { story_ttl_hours: 12 }, headers: headers, as: :json

    expect(response).to have_http_status(200)
    expect(Souq::Story.ttl_hours).to eq(12)
  end

  it 'refuses a duration out of range or an unknown field' do
    patch '/api/v1/souq/admin/settings', params: { story_ttl_hours: 0 }, headers: headers, as: :json
    expect(response).to have_http_status(422)

    patch '/api/v1/souq/admin/settings', params: { taxonomy_version: 99 }, headers: headers, as: :json
    expect(response).to have_http_status(422)
    expect(Souq::Setting.find_by(id: 1)).to be_nil
  end

  context 'without manage_taxonomies' do
    let(:user) { Fabricate(:user) }

    it 'answers 403' do
      patch '/api/v1/souq/admin/settings', params: { story_ttl_hours: 48 }, headers: headers, as: :json

      expect(response).to have_http_status(403)
      expect(Souq::Story.ttl_hours).to eq(24)
    end
  end
end
