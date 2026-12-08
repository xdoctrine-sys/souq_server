# frozen_string_literal: true

require 'rails_helper'
require_relative '../../support/taxonomy'
require_relative '../../support/taxonomy_cache'
require_relative '../../support/taxonomy_document'
require_relative '../../support/attributes'
require_relative '../../support/schema_reference'

# T7: the admin API (design section 6.4). Every write is authorized by
# `manage_taxonomies`, goes through the SOUQ services, creates one audit line
# and increments the taxonomy version; a stale lock_version and a non-empty
# delete answer 409 with the reason.
RSpec.describe 'SOUQ admin API', type: :request do
  include_context 'with API authentication', user_fabricator: :admin_user, oauth_scopes: 'admin:read admin:write'
  include SouqSchemaReference

  let!(:vehicles) { reference_category('vehicles', 'Vehicles', 'مركبات') }
  let!(:cars) { reference_category('cars', 'Cars', 'سيارات', parent: vehicles) }
  let!(:boats) { reference_category('boats', 'Boats', 'قوارب', parent: vehicles) }

  before do
    boats.update!(position: 1)
    write_taxonomy_version(5)
    Souq::TaxonomyCache.reset!
  end

  def json
    response.parsed_body
  end

  # One write = one audit line and one version increment.
  def expect_one_audited_write(action)
    audits = Souq::AuditLog.count
    yield
    expect(Souq::AuditLog.count).to eq(audits + 1)
    expect(Souq::AuditLog.order(:id).last).to have_attributes(action: action, account_id: user.account.id)
    expect(read_taxonomy_version).to eq(6)
  end

  describe 'authorization' do
    it 'answers 200 to an admin with manage_taxonomies' do
      get '/api/v1/souq/admin/categories', headers: headers

      expect(response).to have_http_status(200)
      expect(json['categories'].pluck('code')).to eq(['vehicles'])
      expect(json['categories'].first['children'].pluck('code')).to eq(%w(cars boats))
      expect(json['categories'].first).to include('lock_version' => 0, 'id' => vehicles.id.to_s)
    end

    context 'without manage_taxonomies' do
      let(:user) { Fabricate(:user) }

      it 'answers 403 on reads and writes and writes nothing' do
        get '/api/v1/souq/admin/categories', headers: headers
        expect(response).to have_http_status(403)

        patch "/api/v1/souq/admin/categories/#{cars.id}", params: { name_en: 'Autos', lock_version: 0 }, headers: headers, as: :json
        expect(response).to have_http_status(403)
        expect(cars.reload.name_en).to eq('Cars')
        expect(Souq::AuditLog.count).to eq(0)
      end
    end

    context 'with a token without the admin scope' do
      let(:scopes) { 'read write' }

      it 'answers 403' do
        get '/api/v1/souq/admin/categories', headers: headers
        expect(response).to have_http_status(403)
      end
    end
  end

  describe 'categories' do
    it 'creates a category under a parent' do
      expect_one_audited_write('create') do
        post '/api/v1/souq/admin/categories', params: {
          code: 'trucks', name_en: 'Trucks', name_ar: 'شاحنات', parent_id: vehicles.id.to_s, position: 0
        }, headers: headers, as: :json
      end

      expect(response).to have_http_status(201)
      trucks = Souq::Category.find_by!(code: 'trucks')
      expect(trucks).to have_attributes(parent: vehicles, position: 0, depth: 1)
      expect(cars.reload.position).to eq(1)
    end

    it 'updates the labels with the current lock_version' do
      expect_one_audited_write('update') do
        patch "/api/v1/souq/admin/categories/#{cars.id}", params: { name_en: 'Autos', lock_version: cars.lock_version }, headers: headers, as: :json
      end

      expect(response).to have_http_status(200)
      expect(json['category']).to include('name_en' => 'Autos', 'lock_version' => 1)
      expect(json['taxonomy_version']).to eq(6)
    end

    it 'answers 409 on a stale lock_version and writes nothing' do
      patch "/api/v1/souq/admin/categories/#{cars.id}", params: { name_en: 'Autos', lock_version: cars.lock_version + 1 }, headers: headers, as: :json

      expect(response).to have_http_status(409)
      expect(cars.reload.name_en).to eq('Cars')
      expect(read_taxonomy_version).to eq(5)
    end

    it 'requires the lock_version on a write' do
      patch "/api/v1/souq/admin/categories/#{cars.id}", params: { name_en: 'Autos' }, headers: headers, as: :json

      expect(response).to have_http_status(422)
      expect(json['details']).to eq('lock_version' => ['is required'])
    end

    it 'refuses to change the code' do
      patch "/api/v1/souq/admin/categories/#{cars.id}", params: { code: 'autos', lock_version: 0 }, headers: headers, as: :json

      expect(response).to have_http_status(422)
      expect(json['details']).to eq('code' => ['cannot be supplied'])
    end

    it 'records a deactivation as such' do
      expect_one_audited_write('deactivate') do
        patch "/api/v1/souq/admin/categories/#{boats.id}", params: { active: false, lock_version: boats.lock_version }, headers: headers, as: :json
      end
      expect(boats.reload).to_not be_active
    end

    it 'moves a category through the T2 service, and answers 409 on a stale version' do
      expect_one_audited_write('move') do
        post "/api/v1/souq/admin/categories/#{boats.id}/move", params: { parent_id: nil, position: 1, lock_version: boats.lock_version }, headers: headers, as: :json
      end
      expect(response).to have_http_status(200)
      expect(boats.reload).to have_attributes(parent_id: nil, depth: 0, position: 1)

      post "/api/v1/souq/admin/categories/#{boats.id}/move", params: { parent_id: vehicles.id, lock_version: 0 }, headers: headers, as: :json
      expect(response).to have_http_status(409)
    end

    it 'refuses a move below itself' do
      post "/api/v1/souq/admin/categories/#{vehicles.id}/move", params: { parent_id: cars.id, lock_version: vehicles.lock_version }, headers: headers, as: :json

      expect(response).to have_http_status(422)
    end

    it 'reorders a sibling list given as string ids' do
      expect_one_audited_write('reorder') do
        post '/api/v1/souq/admin/categories/reorder', params: { parent_id: vehicles.id.to_s, ordered_ids: [boats.id.to_s, cars.id.to_s] }, headers: headers, as: :json
      end

      expect(response).to have_http_status(200)
      expect([boats.reload.position, cars.reload.position]).to eq([0, 1])
    end

    it 'answers 409 with the reason when deleting a category that has children' do
      delete "/api/v1/souq/admin/categories/#{vehicles.id}", params: { lock_version: vehicles.lock_version }, headers: headers, as: :json

      expect(response).to have_http_status(409)
      expect(json['error']).to eq('category has child categories; deactivate it instead')
      expect(Souq::Category.exists?(vehicles.id)).to be(true)
    end

    it 'answers 409 with the reason when deleting a category that has listings' do
      Fabricate(:souq_listing, category: boats)

      delete "/api/v1/souq/admin/categories/#{boats.id}", params: { lock_version: boats.reload.lock_version }, headers: headers, as: :json

      expect(response).to have_http_status(409)
      expect(json['error']).to eq('category has listings; deactivate it instead')
    end

    it 'deletes an empty category and renumbers its siblings' do
      expect_one_audited_write('delete') do
        delete "/api/v1/souq/admin/categories/#{cars.id}", params: { lock_version: cars.lock_version }, headers: headers, as: :json
      end

      expect(response).to have_http_status(200)
      expect(Souq::Category.exists?(cars.id)).to be(false)
      expect(boats.reload.position).to eq(0)
    end
  end

  describe 'category rules' do
    let!(:condition) { reference_definition('condition', 0, 'single_option') }

    before do
      reference_option(condition, 'new')
      reference_option(condition, 'used')
    end

    it 'replaces the rules and returns the effective schema' do
      expect_one_audited_write('update') do
        put "/api/v1/souq/admin/categories/#{vehicles.id}/attributes", params: {
          rules: [{ definition: 'condition', mode: 'enable', required: true }],
        }, headers: headers, as: :json
      end

      expect(response).to have_http_status(200)
      expect(json['rules']).to eq([{ 'definition' => 'condition', 'mode' => 'enable', 'required' => true, 'position' => nil, 'config' => {}, 'condition' => nil }])
      expect(json['schema'].pluck('code')).to eq(['condition'])

      get "/api/v1/souq/admin/categories/#{cars.id}/attributes", headers: headers
      expect(json['rules']).to eq([])
      expect(json['schema'].pluck('code')).to eq(['condition'])
    end

    it 'refuses a change that orphans a descendant override and reports it per category' do
      reference_rule(vehicles, condition, mode: :enable)
      reference_rule(cars, condition, mode: :override, config: { 'allowed_option_codes' => ['new'] })

      put "/api/v1/souq/admin/categories/#{vehicles.id}/attributes", params: { rules: [] }, headers: headers, as: :json

      expect(response).to have_http_status(422)
      expect(json['details'].dig('cars', 'condition').pluck('code')).to include('override_without_inherited')
      expect(Souq::CategoryAttribute.where(category: vehicles)).to exist
      expect(read_taxonomy_version).to eq(5)
    end
  end

  describe 'attribute catalog' do
    it 'creates a definition, adds an option and retires it' do
      expect_one_audited_write('create') do
        post '/api/v1/souq/admin/attribute_definitions', params: {
          code: 'fuel', name_en: 'Fuel', name_ar: 'الوقود', data_type: 'single_option', filter_widget: 'select'
        }, headers: headers, as: :json
      end
      expect(response).to have_http_status(201)

      post '/api/v1/souq/admin/attribute_definitions/fuel/options', params: { code: 'petrol', name_en: 'Petrol', name_ar: 'بنزين' }, headers: headers, as: :json
      expect(response).to have_http_status(201)
      option_id = json.dig('option', 'id')

      patch "/api/v1/souq/admin/attribute_definitions/fuel/options/#{option_id}", params: { active: false }, headers: headers, as: :json
      expect(response).to have_http_status(200)
      expect(json['option']).to include('code' => 'petrol', 'active' => false)

      get '/api/v1/souq/admin/attribute_definitions', headers: headers
      expect(json['attribute_definitions'].find { |row| row['code'] == 'fuel' }['options'].pluck('code')).to eq(['petrol'])
      expect(read_taxonomy_version).to eq(8)
    end

    it 'refuses to retire an option a rule still restricts to' do
      condition = reference_definition('condition', 0, 'single_option')
      used = reference_option(condition, 'used')
      reference_option(condition, 'new')
      reference_rule(vehicles, condition, mode: :enable, config: { 'allowed_option_codes' => ['used'] })

      patch "/api/v1/souq/admin/attribute_definitions/condition/options/#{used.id}", params: { active: false }, headers: headers, as: :json

      expect(response).to have_http_status(422)
      expect(used.reload).to be_active
    end
  end

  describe 'markets' do
    it 'creates a market and sets its ordered categories' do
      post '/api/v1/souq/admin/markets', params: { code: 'motors', name_en: 'Motors', name_ar: 'محركات' }, headers: headers, as: :json
      expect(response).to have_http_status(201)

      expect_one_audited_write('update') do
        write_taxonomy_version(5)
        put '/api/v1/souq/admin/markets/motors/categories', params: { categories: %w(boats cars) }, headers: headers, as: :json
      end
      expect(json.dig('market', 'categories')).to eq(%w(boats cars))
    end
  end

  describe 'taxonomy document' do
    it 'exports the document and dry-runs an import without writing' do
      get '/api/v1/souq/admin/taxonomy/export', headers: headers
      expect(response).to have_http_status(200)
      document = json

      post '/api/v1/souq/admin/taxonomy/import?dry_run=true', params: document.merge('categories' => document['categories'].first(1)).to_json,
                                                              headers: headers.merge('Content-Type' => 'application/json')

      expect(response).to have_http_status(200)
      expect(json['dry_run']).to be(true)
      expect(json.dig('categories', 'deactivated')).to contain_exactly('cars', 'boats')
      expect(Souq::Category.where(active: false)).to_not exist
    end

    it 'reports an invalid document with every problem' do
      post '/api/v1/souq/admin/taxonomy/import', params: { format_version: 2 }.to_json, headers: headers.merge('Content-Type' => 'application/json')

      expect(response).to have_http_status(422)
      expect(json['details']).to include('format_version')
    end
  end

  describe 'listing moderation' do
    it 'hides a listing and restores it, with an audit line and no version change' do
      listing = Fabricate(:souq_listing, category: boats)

      patch "/api/v1/souq/admin/listings/#{listing.id}", params: { state: 'hidden' }, headers: headers, as: :json
      expect(response).to have_http_status(200)
      expect(listing.reload).to be_state_hidden
      expect(Souq::AuditLog.order(:id).last).to have_attributes(action: 'moderate', target_type: 'Souq::Listing')

      patch "/api/v1/souq/admin/listings/#{listing.id}", params: { state: 'active' }, headers: headers, as: :json
      expect(listing.reload).to be_state_active
      expect(read_taxonomy_version).to eq(5)
    end
  end
end
