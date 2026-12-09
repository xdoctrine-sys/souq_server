# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# T16: Discussions feed of a category or a market (design section 7.4).
RSpec.describe 'SOUQ Discussions feed', type: :request do
  let!(:vehicles) { Fabricate(:souq_category, code: 'vehicles', hashtag: 'vehicles', hashtag_ar: 'مركبات') }
  let!(:cars) { Fabricate(:souq_category, code: 'cars', hashtag: 'cars', hashtag_ar: 'سيارات', parent: vehicles) }
  let(:author) { Fabricate(:account) }

  before do
    Fabricate(:souq_category, code: 'real_estate', hashtag: 'real_estate')
    write_taxonomy_version(51)
    Souq::TaxonomyCache.reset!
  end

  def post_with(*names, account: author, visibility: :public, local: true)
    tags = Tag.find_or_create_by_names(names)
    attributes = local ? {} : { local: false, uri: "https://remote.example/#{SecureRandom.hex(4)}" }
    Fabricate(:status, account:, visibility:, tags:, **attributes)
  end

  def feed(path, headers: {}, **query)
    get path, params: query, headers: headers
  end

  def ids
    expect(response).to have_http_status(200)
    response.parsed_body.map { |status| status['id'].to_i }
  end

  it 'shows a #cars post without listing in the cars and vehicles feeds, and leaves out posts with a listing' do
    social = post_with('cars')
    listed = post_with('cars')
    Fabricate(:souq_listing, status: listed, account: author, category: cars, category_code: 'cars')
    post_with('real_estate')

    feed('/api/v1/souq/categories/cars/feed')
    expect(ids).to eq([social.id])

    feed('/api/v1/souq/categories/vehicles/feed')
    expect(ids).to eq([social.id])
  end

  it 'also reads the Arabic hashtag' do
    arabic = post_with('سيارات')

    feed('/api/v1/souq/categories/vehicles/feed')

    expect(ids).to eq([arabic.id])
  end

  it 'reads every hashtag of a large subtree, beyond the 4 tags TagFeed keeps' do
    leaves = Array.new(6) { |index| Fabricate(:souq_category, code: "cars__brand_#{index}", hashtag: "brand_#{index}", parent: cars) }
    write_taxonomy_version(52)
    Souq::TaxonomyCache.reset!
    posts = leaves.map { |leaf| post_with(leaf.hashtag) }

    feed('/api/v1/souq/categories/vehicles/feed', limit: '40')

    expect(ids).to match_array(posts.map(&:id))
  end

  it 'serves the feed of a market from its categories' do
    motors = Fabricate(:souq_market, code: 'motors')
    Fabricate(:souq_market_category, market: motors, category: vehicles)
    car_post = post_with('cars')
    post_with('real_estate')

    feed('/api/v1/souq/markets/motors/feed')

    expect(ids).to eq([car_post.id])
  end

  it 'keeps local posts by default and adds remote ones with local=false' do
    local_post = post_with('cars')
    remote_post = post_with('cars', account: Fabricate(:account, domain: 'remote.example', username: 'remote_seller'), local: false)

    feed('/api/v1/souq/categories/cars/feed')
    expect(ids).to eq([local_post.id])

    feed('/api/v1/souq/categories/cars/feed', local: 'false')
    expect(ids).to contain_exactly(local_post.id, remote_post.id)
  end

  it 'leaves out unlisted posts and suspended authors' do
    kept = post_with('cars')
    post_with('cars', visibility: :unlisted)
    post_with('cars', account: Fabricate(:account, suspended_at: Time.current))

    feed('/api/v1/souq/categories/cars/feed')

    expect(ids).to eq([kept.id])
  end

  it 'leaves out authors the viewer blocked' do
    viewer = Fabricate(:user).account
    token = Fabricate(:accessible_access_token, resource_owner_id: viewer.user.id, scopes: 'read:statuses')
    blocked = Fabricate(:account)
    viewer.block!(blocked)
    kept = post_with('cars')
    post_with('cars', account: blocked)

    feed('/api/v1/souq/categories/cars/feed', headers: { 'Authorization' => "Bearer #{token.token}" })

    expect(ids).to eq([kept.id])
  end

  it 'paginates with max_id and announces the next page in the Link header' do
    older = post_with('cars')
    newer = post_with('cars')

    feed('/api/v1/souq/categories/cars/feed', limit: '1')
    expect(ids).to eq([newer.id])
    next_link = LinkHeader.parse(response.headers['Link']).find_link(%w(rel next)).href
    expect(Rack::Utils.parse_query(URI.parse(next_link).query)).to include('max_id' => newer.id.to_s, 'limit' => '1')

    get next_link
    expect(ids).to eq([older.id])
  end

  it 'answers 404 for an unknown or inactive category and an unknown market, and [] when no hashtag was ever used' do
    feed('/api/v1/souq/categories/boats/feed')
    expect(response).to have_http_status(404)

    feed('/api/v1/souq/markets/nope/feed')
    expect(response).to have_http_status(404)

    feed('/api/v1/souq/categories/real_estate/feed')
    expect(ids).to be_empty
  end

  it 'answers 404 when SOUQ_SOCIAL_FEED_ENABLED=false' do
    post_with('cars')
    allow(Souq).to receive(:configuration).and_return(Souq::Configuration.new('SOUQ_SOCIAL_FEED_ENABLED' => 'false'))

    feed('/api/v1/souq/categories/cars/feed')

    expect(response).to have_http_status(404)
  end

  describe 'TagFeed contract' do
    it 'still has the signature and hooks Souq::CategoryFeed relies on' do
      expect(TagFeed.superclass).to eq(PublicFeed)
      expect(TagFeed.instance_method(:initialize).parameters).to eq([%i(req tag), %i(req account), %i(opt options)])
      expect(TagFeed.instance_method(:get).parameters).to eq([%i(req limit), %i(opt max_id), %i(opt since_id), %i(opt min_id)])
      expect(TagFeed.private_instance_methods(false)).to include(:tags_for, :tagged_with_any_scope)
      expect(PublicFeed.instance_method(:public_scope).arity).to eq(0)
      expect(TagFeed.instance_method(:tags_for).parameters).to eq([%i(req names)])
    end
  end
end
