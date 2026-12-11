# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# F2 (design section 10.3): `scope=gulf` adds the listings of active peers.
RSpec.describe 'SUQ gulf search', type: :request do
  let!(:cars) { Fabricate(:souq_category, code: 'cars') }
  let!(:kuwait) { Souq::Peer.create!(domain: 'kw.example', country_code: 'KW', currency: 'KWD') }
  let!(:saudi) { Souq::Peer.create!(domain: 'sa.example', country_code: 'SA', currency: 'SAR') }

  let!(:local_listing) { listing(Fabricate(:account), currency: 'QAR') }
  let!(:kuwait_listing) { listing(Fabricate(:account, domain: 'kw.example'), peer: kuwait, currency: 'KWD', price_minor: 5_000) }
  let!(:saudi_listing) { listing(Fabricate(:account, domain: 'sa.example'), peer: saudi, currency: 'SAR', price_minor: 2_000) }
  let!(:unknown_category) { listing(Fabricate(:account, domain: 'kw.example'), peer: kuwait, currency: 'KWD', category: nil, category_code: 'camels') }

  before do
    write_taxonomy_version(3)
    Souq::TaxonomyCache.reset!
  end

  def listing(account, peer: nil, category: cars, category_code: 'cars', **fields)
    status = Fabricate(:status, account: account, visibility: :public, local: peer.nil?, uri: peer && "https://#{peer.domain}/statuses/#{SecureRandom.hex(4)}")
    Fabricate(:souq_listing, status: status, account: account, category: category, category_code: category_code, local: peer.nil?, peer: peer, **fields).status_id
  end

  def search(**query)
    get '/api/v1/souq/listings', params: query
  end

  def ids
    expect(response).to have_http_status(200)
    response.parsed_body.map { |status| status['id'].to_i }
  end

  it 'returns only the listings of this server by default' do
    search
    expect(ids).to eq [local_listing]

    search(category: 'cars')
    expect(ids).to eq [local_listing]
  end

  it 'adds the listings of active peers with a known category in scope=gulf' do
    search(scope: 'gulf')
    expect(ids).to contain_exactly(local_listing, kuwait_listing, saudi_listing)
    expect(ids).to_not include(unknown_category)

    kuwait.update!(active: false)
    search(scope: 'gulf', category: 'cars')
    expect(ids).to contain_exactly(local_listing, saudi_listing)
  end

  it 'narrows the gulf to one country' do
    search(scope: 'gulf', country: 'KW')
    expect(ids).to eq [kuwait_listing]

    search(scope: 'gulf', country: 'QA')
    expect(ids).to eq [local_listing]
  end

  it 'filters and sorts by price in the currency of another country' do
    search(scope: 'gulf', currency: 'KWD', sort: 'price_asc')
    expect(ids).to eq [kuwait_listing]

    search(currency: 'KWD')
    expect(response).to have_http_status(422)
  end

  it 'rejects an unknown scope and a country outside the gulf scope' do
    search(scope: 'world')
    expect(response.parsed_body.dig('details', 'scope')).to be_present

    search(country: 'KW')
    expect(response.parsed_body.dig('details', 'country')).to eq ['requires scope=gulf']

    search(scope: 'gulf', country: 'kw')
    expect(response).to have_http_status(422)
  end
end
