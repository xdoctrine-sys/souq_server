# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# Design question Q5: a listing runs out after SOUQ_LISTING_TTL_DAYS, its
# seller renews it, and the seller keeps reading every listing they own.
RSpec.describe 'SOUQ listing expiry', type: :request do
  include_context 'with API authentication', oauth_scopes: 'read read:statuses write write:statuses'

  let(:other) { Fabricate(:user) }
  let!(:vehicles) { Fabricate(:souq_category, code: 'vehicles') }
  let!(:cars) { Fabricate(:souq_category, code: 'cars', hashtag: 'cars', parent: vehicles) }

  before do
    write_taxonomy_version(12)
    Souq::TaxonomyCache.reset!
  end

  def fabricate_listing(account: user.account, created_at: Time.current, **overrides)
    status = Fabricate(:status, account:, visibility: :public, created_at:)
    Fabricate(:souq_listing, status:, account:, category: cars, category_code: 'cars', published_at: status.created_at, **overrides)
  end

  def listing_json
    response.parsed_body.fetch('souq_listing')
  end

  def ids
    expect(response).to have_http_status(200)
    response.parsed_body.map { |status| status['id'].to_i }
  end

  describe 'publication' do
    it 'gives a new listing the configured period' do
      freeze_time do
        post '/api/v1/souq/listings', params: { status: { status: 'For sale', visibility: 'public' }, listing: { category: 'cars', title: 'Car', price_mode: 'free' } }, headers: headers

        expect(response).to have_http_status(200)
        listing = Souq::Listing.last
        expect(listing.expires_at).to eq(listing.published_at + 60.days)
        expect(listing_json.fetch('expires_at')).to eq(listing.expires_at.iso8601)
        expect(listing_json.fetch('state')).to eq('active')
      end
    end
  end

  describe 'a listing past its date' do
    it 'reads as expired without any write, for active and reserved listings only' do
      active = fabricate_listing(expires_at: 1.minute.ago)
      reserved = fabricate_listing(state: 'reserved', expires_at: 1.minute.ago)
      sold = fabricate_listing(state: 'sold', sold_at: 1.day.ago, expires_at: 1.minute.ago)

      states = [active, reserved, sold].map do |listing|
        get "/api/v1/souq/listings/#{listing.id}", headers: headers
        listing_json.fetch('state')
      end

      expect(states).to eq(%w(expired expired sold))
      expect([active, reserved].map { |listing| listing.reload.state }).to eq(%w(active reserved))
    end

    it 'stays readable by everybody as a status, and leaves the search' do
      listing = fabricate_listing(account: other.account, expires_at: 1.minute.ago)

      get "/api/v1/statuses/#{listing.status_id}", headers: headers
      expect(response).to have_http_status(200)
      expect(listing_json.fetch('state')).to eq('expired')

      get '/api/v1/souq/listings', headers: headers
      expect(ids).to be_empty
    end

    it 'cannot change state before it is renewed' do
      listing = fabricate_listing(expires_at: 1.minute.ago)

      post "/api/v1/souq/listings/#{listing.id}/state", params: { state: 'reserved' }, headers: headers

      expect(response).to have_http_status(422)
      expect(response.parsed_body.fetch('details').fetch('listing.state')).to include('cannot be changed by the owner')
      expect(listing.reload.state).to eq('active')
    end
  end

  describe 'POST /api/v1/souq/listings/:id/renew' do
    it 'puts an expired listing back on sale for a full period and refreshes the cards' do
      listing = fabricate_listing(created_at: 61.days.ago, expires_at: 1.day.ago)

      freeze_time do
        post "/api/v1/souq/listings/#{listing.id}/renew", headers: headers

        expect(response).to have_http_status(200)
        expect(listing_json).to include('state' => 'active', 'expires_at' => 60.days.from_now.iso8601)
        expect(listing.reload.expires_at).to eq(60.days.from_now)
        expect(listing.published_at).to be_within(1.second).of(61.days.ago)
        expect(listing.status.edited_at).to be_nil
        expect(DistributionWorker.jobs.pluck('args')).to eq([[listing.status_id, { 'update' => true, 'skip_notifications' => true }]])
        expect(ActivityPub::StatusUpdateDistributionWorker.jobs.pluck('args').map(&:first)).to eq([listing.status_id])
      end

      get '/api/v1/souq/listings', headers: headers
      expect(ids).to eq([listing.status_id])
    end

    it 'restores a listing stored as expired and keeps a reserved one reserved' do
      stored = fabricate_listing(state: 'expired', expires_at: 1.day.ago)
      reserved = fabricate_listing(state: 'reserved', expires_at: 1.day.ago)

      [stored, reserved].each { |listing| post "/api/v1/souq/listings/#{listing.id}/renew", headers: headers }

      expect(stored.reload.state).to eq('active')
      expect(reserved.reload.state).to eq('reserved')
      expect([stored, reserved].map(&:lapsed?)).to eq([false, false])
    end

    it 'extends a listing that has not run out yet' do
      listing = fabricate_listing(expires_at: 3.days.from_now)

      freeze_time do
        post "/api/v1/souq/listings/#{listing.id}/renew", headers: headers

        expect(response).to have_http_status(200)
        expect(listing.reload.expires_at).to eq(60.days.from_now)
      end
    end

    it 'refuses a sold listing and a listing hidden by a moderator' do
      sold = fabricate_listing(state: 'sold', sold_at: 1.day.ago, expires_at: 1.day.ago)
      hidden = fabricate_listing(state: 'hidden', expires_at: 1.day.ago)

      [sold, hidden].each do |listing|
        post "/api/v1/souq/listings/#{listing.id}/renew", headers: headers

        expect(response).to have_http_status(422)
        expect(response.parsed_body.fetch('details').fetch('listing.state')).to include('cannot be renewed')
      end
      expect(sold.reload.expires_at).to be_within(1.minute).of(1.day.ago)
      expect(hidden.reload.state).to eq('hidden')
      expect(DistributionWorker.jobs).to be_empty
    end

    it 'answers 403 for the listing of another account, 401 without a token and 404 for an unknown id' do
      listing = fabricate_listing(account: other.account, expires_at: 1.day.ago)

      post "/api/v1/souq/listings/#{listing.id}/renew", headers: headers
      expect(response).to have_http_status(403)

      post "/api/v1/souq/listings/#{listing.id}/renew"
      expect(response).to have_http_status(401)

      post '/api/v1/souq/listings/0/renew', headers: headers
      expect(response).to have_http_status(404)
      expect(listing.reload.expires_at).to be_within(1.minute).of(1.day.ago)
    end
  end

  describe 'GET /api/v1/souq/accounts/:account_id/listings' do
    let!(:active) { fabricate_listing(created_at: 5.hours.ago, expires_at: 30.days.from_now) }
    let!(:lapsed) { fabricate_listing(created_at: 4.hours.ago, expires_at: 1.day.ago) }
    let!(:stored_expired) { fabricate_listing(created_at: 3.hours.ago, state: 'expired', expires_at: 1.day.ago) }
    let!(:hidden) { fabricate_listing(created_at: 2.hours.ago, state: 'hidden') }
    let!(:old_sold) { fabricate_listing(created_at: 1.hour.ago, state: 'sold', sold_at: 2.days.ago, expires_at: 1.day.ago) }

    def seller_listings(request_headers, **query)
      get "/api/v1/souq/accounts/#{user.account.id}/listings", params: query, headers: request_headers
    end

    it 'shows the seller every listing they own, by the state on the card' do
      seller_listings(headers, state: %w(active reserved sold expired hidden))
      expect(ids).to eq([old_sold, hidden, stored_expired, lapsed, active].map(&:status_id))

      seller_listings(headers, state: %w(expired))
      expect(ids).to eq([stored_expired, lapsed].map(&:status_id))
      expect(response.parsed_body.map { |status| status.dig('souq_listing', 'state') }).to eq(%w(expired expired))

      seller_listings(headers, state: %w(hidden))
      expect(ids).to eq([hidden.status_id])

      seller_listings(headers)
      expect(ids).to eq([active.status_id])
    end

    it 'keeps expired and hidden listings from everybody else' do
      other_token = Fabricate(:accessible_access_token, resource_owner_id: other.id, scopes: 'read read:statuses')
      other_headers = { 'Authorization' => "Bearer #{other_token.token}" }

      [other_headers, {}].each do |request_headers|
        seller_listings(request_headers, state: %w(expired))
        expect(response).to have_http_status(422)
        expect(response.parsed_body.fetch('details').fetch('state')).to include('must be one of active, reserved, sold')

        seller_listings(request_headers, state: %w(active reserved sold))
        expect(ids).to eq([active.status_id])
      end
    end
  end
end
