# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'
require_relative '../support/attributes'
require_relative '../support/schema_reference'

# T12: listing search and listings of a seller (design section 6.3).
RSpec.describe 'SOUQ listing search', type: :request do
  include SouqSchemaReference

  let!(:reference) { install_reference_schema }
  let(:cars) { reference[:cars] }
  let(:vehicles) { reference[:vehicles] }
  let(:spare_parts) { reference[:spare_parts] }
  let(:real_estate) { reference[:real_estate] }
  let(:seller) { Fabricate(:account) }

  let!(:doha) { Fabricate(:souq_location, code: 'doha', kind: 'region') }
  let!(:west_bay) { Fabricate(:souq_location, code: 'doha__west_bay', kind: 'city', parent: doha) }
  let!(:wakra) { Fabricate(:souq_location, code: 'wakra', kind: 'region') }

  before do
    write_taxonomy_version(31)
    Souq::TaxonomyCache.reset!
  end

  def listing(category: cars, account: seller, visibility: :public, created_at: Time.current, **fields)
    status = Fabricate(:status, account:, visibility:, created_at:)
    Fabricate(:souq_listing, status:, account:, category:, category_code: category.code, published_at: status.created_at, **fields)
  end

  def search(**query)
    get '/api/v1/souq/listings', params: query, headers: request_headers
  end

  def request_headers
    {}
  end

  def ids
    expect(response).to have_http_status(200)
    response.parsed_body.map { |status| status['id'].to_i }
  end

  def details
    expect(response).to have_http_status(422)
    response.parsed_body.fetch('details')
  end

  def next_link
    response.headers['Link']&.then { |header| LinkHeader.parse(header).find_link(%w(rel next))&.href }
  end

  describe 'results' do
    it 'returns statuses with their listing, newest first' do
      older = listing(created_at: 2.hours.ago)
      newer = listing(created_at: 1.hour.ago)

      search

      expect(ids).to eq([newer.status_id, older.status_id])
      expect(response.parsed_body.first.dig('souq_listing', 'id')).to eq(newer.id.to_s)
    end

    it 'leaves out deleted statuses, suspended and silenced sellers, unlisted, hidden, expired and sold listings' do
      kept = listing
      listing.status.discard
      listing(account: Fabricate(:account, suspended_at: Time.current))
      listing(account: Fabricate(:account, silenced_at: Time.current))
      listing(visibility: :unlisted)
      listing(state: :hidden)
      listing(state: :sold)
      listing(expires_at: 1.minute.ago)

      search

      expect(ids).to eq([kept.status_id])
    end
  end

  describe 'filters' do
    it 'searches a category with its subcategories, or alone with descendants=false' do
      car = listing(category: cars)
      part = listing(category: spare_parts)
      listing(category: real_estate)

      search(category: 'vehicles')
      expect(ids).to contain_exactly(car.status_id, part.status_id)

      search(category: 'cars')
      expect(ids).to eq([car.status_id])

      search(category: 'vehicles', descendants: 'false')
      expect(ids).to be_empty
    end

    it 'leaves inactive subcategories out of a category search' do
      part = listing(category: spare_parts)
      spare_parts.update!(active: false)
      write_taxonomy_version(32)
      Souq::TaxonomyCache.reset!

      search(category: 'vehicles')

      expect(ids).to_not include(part.status_id)
    end

    it 'searches the categories of a market and their subcategories' do
      motors = Fabricate(:souq_market, code: 'motors')
      Fabricate(:souq_market_category, market: motors, category: vehicles)
      car = listing(category: cars)
      listing(category: real_estate)

      search(market: 'motors')
      expect(ids).to eq([car.status_id])

      search(market: 'motors', category: 'real_estate')
      expect(ids).to be_empty
    end

    it 'searches a location with its sub-areas' do
      in_doha = listing(location: doha)
      in_west_bay = listing(location: west_bay)
      listing(location: wakra)

      search(location: 'doha')
      expect(ids).to contain_exactly(in_doha.status_id, in_west_bay.status_id)

      search(location: 'doha__west_bay')
      expect(ids).to eq([in_west_bay.status_id])
    end

    it 'filters by price range in the server currency' do
      cheap = listing(price_minor: 2_000_000)
      middle = listing(price_minor: 4_500_000)
      listing(price_minor: 9_000_000)
      listing(price_mode: 'free', price_minor: nil, currency: nil)

      search(price_min: '20000', price_max: '60000')
      expect(ids).to contain_exactly(cheap.status_id, middle.status_id)

      search(price_min: '20000.01')
      expect(ids).to_not include(cheap.status_id)
    end

    it 'filters by price mode, which also finds listings without an amount' do
      free = listing(price_mode: 'free', price_minor: nil, currency: nil)
      on_request = listing(price_mode: 'on_request', price_minor: nil, currency: nil)
      listing

      search(price_mode: %w(free on_request))

      expect(ids).to contain_exactly(free.status_id, on_request.status_id)
    end

    it 'returns active listings by default, reserved ones on request, sold ones when asked' do
      active = listing
      reserved = listing(state: :reserved)
      sold = listing(state: :sold)

      search
      expect(ids).to eq([active.status_id])

      search(include_reserved: 'true')
      expect(ids).to contain_exactly(active.status_id, reserved.status_id)

      search(state: %w(sold))
      expect(ids).to eq([sold.status_id])
    end

    it 'filters by option, several options as OR, numeric range and boolean' do
      corolla = listing(attribute_values: { 'transaction_type' => 'sale', 'brand' => 'toyota', 'model' => 'corolla', 'year' => 2019, 'mileage_km' => 85_000 })
      patrol = listing(attribute_values: { 'transaction_type' => 'sale', 'brand' => 'nissan', 'model' => 'patrol', 'year' => 2015, 'mileage_km' => 210_000 })
      rented = listing(category: real_estate, attribute_values: { 'transaction_type' => 'rent', 'area_m2' => '120.5', 'furnished' => true })

      search(category: 'cars', attr: { brand: 'toyota' })
      expect(ids).to eq([corolla.status_id])

      search(category: 'cars', attr: { model: %w(corolla patrol) })
      expect(ids).to contain_exactly(corolla.status_id, patrol.status_id)

      search(category: 'cars', attr: { year: { gte: '2018' }, mileage_km: { lte: '100000' } })
      expect(ids).to eq([corolla.status_id])

      search(category: 'vehicles', attr: { year: '2015' })
      expect(ids).to eq([patrol.status_id])

      search(category: 'real_estate', attr: { furnished: 'true', area_m2: { gt: '100' } })
      expect(ids).to eq([rented.status_id])
    end

    it 'combines filters' do
      match = listing(location: west_bay, price_minor: 4_000_000, attribute_values: { 'transaction_type' => 'sale', 'brand' => 'toyota', 'year' => 2020 })
      listing(location: wakra, price_minor: 4_000_000, attribute_values: { 'transaction_type' => 'sale', 'brand' => 'toyota', 'year' => 2020 })
      listing(location: west_bay, price_minor: 9_000_000, attribute_values: { 'transaction_type' => 'sale', 'brand' => 'toyota', 'year' => 2020 })
      listing(location: west_bay, price_minor: 4_000_000, attribute_values: { 'transaction_type' => 'sale', 'brand' => 'nissan', 'year' => 2020 })
      listing(location: west_bay, price_minor: 4_000_000, attribute_values: { 'transaction_type' => 'sale', 'brand' => 'toyota', 'year' => 2010 })

      search(category: 'cars', location: 'doha', price_max: '50000', attr: { brand: 'toyota', year: { gte: '2018' } })
      expect(ids).to eq([match.status_id])
    end
  end

  describe 'refused filters' do
    it 'refuses an attribute outside the category schema, an unknown option and an attribute without category' do
      search(category: 'spare_parts', attr: { year: '2019' })
      expect(details).to eq('attr[year]' => ['is not part of the category schema'])

      search(category: 'cars', attr: { brand: 'tesla' })
      expect(details).to eq('attr[brand]' => ['has unknown options: tesla'])

      search(attr: { brand: 'toyota' })
      expect(details).to eq('attr' => ['requires a category'])
    end

    it 'refuses unknown categories, markets, locations, sorts, states and price values' do
      search(category: 'boats', market: 'nope', location: 'mars', sort: 'cheapest', state: %w(hidden), price_min: 'abc', currency: 'EUR')

      expect(details.keys).to contain_exactly('category', 'market', 'location', 'sort', 'state', 'currency')
    end

    it 'refuses a malformed bound and an amount more precise than the currency' do
      search(category: 'cars', attr: { year: { gte: 'soon' } }, price_min: '10.001')

      expect(details.keys).to contain_exactly('attr[year]', 'price_min')
    end
  end

  describe 'sorting and pagination' do
    it 'sorts by price both ways and leaves listings without an amount out' do
      low = listing(price_minor: 100_000)
      high = listing(price_minor: 900_000)
      listing(price_mode: 'free', price_minor: nil, currency: nil)

      search(sort: 'price_asc')
      expect(ids).to eq([low.status_id, high.status_id])

      search(sort: 'price_desc')
      expect(ids).to eq([high.status_id, low.status_id])
    end

    it 'refuses a cursor modified by hand and a cursor of another sort' do
      2.times { |index| listing(price_minor: 100_000 + index) }
      search(sort: 'price_asc', limit: '1')
      cursor = Rack::Utils.parse_query(URI.parse(next_link).query).fetch('cursor')

      search(sort: 'price_asc', cursor: "#{cursor}x")
      expect(details).to eq('cursor' => ['is invalid'])

      search(sort: 'newest', cursor:)
      expect(details).to eq('cursor' => ['does not match the sort'])
    end

    it 'keeps accepting max_id for the newest sort' do
      first = listing(created_at: 3.hours.ago)
      second = listing(created_at: 2.hours.ago)
      third = listing(created_at: 1.hour.ago)

      search(max_id: third.status_id.to_s)
      expect(ids).to eq([second.status_id, first.status_id])

      search(max_id: second.status_id.to_s, limit: '1')
      expect(ids).to eq([first.status_id])
    end

    it 'repeats the filters in the next link' do
      2.times { listing }

      search(category: 'cars', limit: '1')

      expect(URI.parse(next_link).path).to eq('/api/v1/souq/listings')
      expect(Rack::Utils.parse_nested_query(URI.parse(next_link).query)).to include('category' => 'cars', 'limit' => '1', 'cursor' => be_present)
    end
  end

  describe 'walking 500 listings' do
    let(:base_time) { Time.utc(2026, 1, 1, 12) }

    # Bulk-inserted rows: 500 statuses and listings, 100 of them at the same
    # price and 50 of them in the same second, so ties must be broken by id.
    before do
      now = Time.current
      rows = Array.new(500) do |index|
        created_at = base_time + (index < 50 ? 0 : index).seconds
        { id: Mastodon::Snowflake.id_at(created_at), created_at: created_at, price_minor: index < 100 ? 500_000 : 100_000 + (index * 1000) }
      end
      Status.insert_all!(rows.map { |row| { id: row[:id], account_id: seller.id, text: 'listing', visibility: Status.visibilities['public'], local: true, created_at: row[:created_at], updated_at: now } })
      Souq::Listing.insert_all!(rows.map do |row|
        { status_id: row[:id], account_id: seller.id, category_id: cars.id, category_code: 'cars', local: true, title: 'Listing',
          price_mode: Souq::Listing.price_modes['fixed'], price_minor: row[:price_minor], currency: 'QAR', published_at: row[:created_at],
          created_at: now, updated_at: now }
      end)
    end

    def walk(sort, insert_after_first_page: nil)
      seen = []
      search(category: 'cars', sort:, limit: '40')
      loop do
        seen.concat(ids)
        if insert_after_first_page
          insert_after_first_page.call
          insert_after_first_page = nil
        end
        link = next_link
        break if link.nil?

        get link, headers: request_headers
      end
      seen
    end

    %w(newest price_asc price_desc).each do |sort|
      it "visits every listing exactly once with sort=#{sort}" do
        seen = walk(sort)

        expect(seen.size).to eq(500)
        expect(seen.uniq.size).to eq(500)
        expect(seen).to match_array(Souq::Listing.pluck(:status_id))
      end
    end

    it 'never repeats nor skips a listing when one is inserted during the walk' do
      inserted = nil
      seen = walk('price_asc', insert_after_first_page: -> { inserted = listing(price_minor: 50_000_000) })

      expect(seen.size).to eq(501)
      expect(seen.uniq.size).to eq(501)
      expect(seen.last).to eq(inserted.status_id)
    end

    it 'does not show a listing published during a newest walk twice' do
      inserted = nil
      seen = walk('newest', insert_after_first_page: -> { inserted = listing(created_at: Time.current) })

      expect(seen.size).to eq(500)
      expect(seen.uniq.size).to eq(500)
      expect(seen).to_not include(inserted.status_id)
    end
  end

  describe 'signed-in viewer' do
    let(:viewer) { Fabricate(:user).account }
    let(:token) { Fabricate(:accessible_access_token, resource_owner_id: viewer.user.id, scopes: 'read:statuses') }

    def request_headers
      { 'Authorization' => "Bearer #{token.token}" }
    end

    it 'leaves out sellers the viewer blocked, muted or is blocked by, and blocked domains' do
      kept = listing
      blocked = Fabricate(:account)
      muted = Fabricate(:account)
      blocker = Fabricate(:account)
      remote = Fabricate(:account, domain: 'blocked.example', username: 'seller')
      viewer.block!(blocked)
      viewer.mute!(muted)
      blocker.block!(viewer)
      viewer.block_domain!('blocked.example')
      [blocked, muted, blocker].each { |account| listing(account:) }
      remote_status = Fabricate(:status, account: remote, visibility: :public, local: false, uri: 'https://blocked.example/1')
      # A remote listing comes from a SUQ peer (F2) and is searched with scope=gulf.
      peer = Souq::Peer.create!(domain: 'blocked.example', country_code: 'KW', currency: 'KWD')
      Souq::Listing.insert_all!([{ status_id: remote_status.id, account_id: remote.id, category_id: cars.id, category_code: 'cars', local: false, peer_id: peer.id, title: 'Remote',
                                   price_mode: Souq::Listing.price_modes['fixed'], price_minor: 1000, currency: 'QAR', published_at: remote_status.created_at,
                                   created_at: Time.current, updated_at: Time.current }])

      search(scope: 'gulf')

      expect(ids).to eq([kept.status_id])
    end
  end

  describe 'GET /api/v1/souq/accounts/:account_id/listings' do
    def seller_listings(account = seller, **query)
      get "/api/v1/souq/accounts/#{account.id}/listings", params: query, headers: request_headers
    end

    it 'lists the seller listings, unlisted included, with the same filters' do
      public_listing = listing(price_minor: 100_000)
      unlisted = listing(visibility: :unlisted, price_minor: 200_000, created_at: 1.minute.ago)
      listing(account: Fabricate(:account))

      seller_listings
      expect(ids).to eq([public_listing.status_id, unlisted.status_id])

      seller_listings(sort: 'price_desc')
      expect(ids).to eq([unlisted.status_id, public_listing.status_id])
    end

    it 'shows nothing for a suspended seller and answers 404 for an unknown one' do
      listing
      seller.suspend!

      seller_listings
      expect(ids).to be_empty

      get '/api/v1/souq/accounts/0/listings'
      expect(response).to have_http_status(404)
    end

    context 'when the seller blocks the viewer' do
      let(:viewer) { Fabricate(:user).account }
      let(:token) { Fabricate(:accessible_access_token, resource_owner_id: viewer.user.id, scopes: 'read:statuses') }

      def request_headers
        { 'Authorization' => "Bearer #{token.token}" }
      end

      it 'shows nothing' do
        listing
        seller.block!(viewer)

        seller_listings

        expect(ids).to be_empty
      end
    end
  end
end
