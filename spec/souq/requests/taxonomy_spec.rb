# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# Public read-only taxonomy API (design section 6.1):
#   GET /api/v1/souq/taxonomy, /markets, /categories, /categories/:code,
#   /locations
# Every endpoint reads the in-memory snapshot (or a constant number of queries
# for the markets and the locations), renders both labels, hides the inactive
# categories, and carries a public cache header and an ETag built on the
# taxonomy version.
RSpec.describe 'SOUQ taxonomy read API', type: :request do
  def count_queries(&block)
    statements = []
    counter = ->(_name, _start, _finish, _id, payload) { statements << payload[:sql] unless payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    statements
  end

  def statements_during(&block)
    statements = []
    counter = ->(_name, _start, _finish, _id, payload) { statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    statements
  end

  context 'with a populated taxonomy' do
    let(:version) { 41 }

    # Three levels under a root, a second root, an inactive root with an active
    # child that must stay out of the tree, their locations and the markets
    # that link them. Built once per example, in this order, because some rows
    # reference the previous ones. Only side effects matter here, so the rows
    # are not exposed as memoized helpers.
    before do
      vehicles = Fabricate(:souq_category, code: 'vehicles', name_en: 'Vehicles', name_ar: 'مركبات', position: 0, listable: false)
      cars = Fabricate(:souq_category, code: 'cars', name_en: 'Cars', name_ar: 'سيارات', parent: vehicles, position: 0, listable: false)
      Fabricate(:souq_category, code: 'toyota', name_en: 'Toyota', name_ar: 'تويوتا', parent: cars, position: 0, listable: true)
      Fabricate(:souq_category, code: 'nissan', name_en: 'Nissan', name_ar: 'نيسان', parent: cars, position: 1, listable: true)
      real_estate = Fabricate(:souq_category, code: 'real_estate', name_en: 'Real estate', name_ar: 'عقارات', position: 1, listable: false)
      Fabricate(:souq_category, code: 'apartments', name_en: 'Apartments', name_ar: 'شقق', parent: real_estate, position: 0, listable: true)
      retired = Fabricate(:souq_category, code: 'retired', name_en: 'Retired', name_ar: 'متوقف', position: 2, active: false, listable: false)
      Fabricate(:souq_category, code: 'retired_child', name_en: 'Retired child', name_ar: 'فرع', parent: retired, position: 0, listable: true)

      qatar = Fabricate(:souq_location, code: 'qatar', name_en: 'Qatar', name_ar: 'قطر', kind: 'region', position: 0)
      doha = Fabricate(:souq_location, code: 'doha', name_en: 'Doha', name_ar: 'الدوحة', kind: 'city', parent: qatar, position: 0)
      Fabricate(:souq_location, code: 'the_pearl', name_en: 'The Pearl', name_ar: 'اللؤلؤة', kind: 'area', parent: doha, position: 0)
      Fabricate(:souq_location, code: 'al_wakrah', name_en: 'Al Wakrah', name_ar: 'الوكرة', kind: 'city', parent: qatar, position: 1)
      retired_region = Fabricate(:souq_location, code: 'retired_region', name_en: 'Retired region', name_ar: 'منطقة', kind: 'region', position: 1, active: false)
      Fabricate(:souq_location, code: 'retired_city', name_en: 'Retired city', name_ar: 'مدينة', kind: 'city', parent: retired_region, position: 0)

      motors = Fabricate(:souq_market, code: 'motors', name_en: 'Motors', name_ar: 'محركات', position: 0)
      property = Fabricate(:souq_market, code: 'property', name_en: 'Property', name_ar: 'عقار', position: 1)
      closed_market = Fabricate(:souq_market, code: 'closed', name_en: 'Closed', name_ar: 'مغلق', position: 2, active: false)
      Fabricate(:souq_market_category, market: motors, category: cars, position: 1, featured: true)
      Fabricate(:souq_market_category, market: motors, category: vehicles, position: 0)
      Fabricate(:souq_market_category, market: property, category: real_estate, position: 0)
      Fabricate(:souq_market_category, market: closed_market, category: vehicles, position: 0)

      write_taxonomy_version(version)
      Souq::TaxonomyCache.reset!
    end

    describe 'GET /api/v1/souq/taxonomy' do
      it 'is public and returns both labels, the trees, the markets and the version' do
        get '/api/v1/souq/taxonomy'

        expect(response).to have_http_status(200)
        expect(response.content_type).to start_with('application/json')
        body = response.parsed_body
        expect(body.fetch('taxonomy_version')).to eq(version)
        expect(body.fetch('markets').pluck('code')).to eq(%w(motors property))
        expect(body.fetch('categories').pluck('code')).to eq(%w(vehicles real_estate))
        expect(body.fetch('locations').pluck('code')).to eq(%w(qatar))
        expect(body.dig('categories', 0)).to include(
          'code' => 'vehicles', 'name_en' => 'Vehicles', 'name_ar' => 'مركبات',
          'path' => ['vehicles'], 'depth' => 0, 'listable' => false
        )
      end

      it 'issues a number of queries that does not depend on the size of the tree' do
        warm_taxonomy_cache
        get '/api/v1/souq/taxonomy' # pays the one-time per-process warm-up

        Souq::TaxonomyCache.reset!
        small = count_queries { get '/api/v1/souq/taxonomy' }
        expect(response).to have_http_status(200)

        20.times { |index| Fabricate(:souq_category, code: "extra_#{index}", position: 10 + index) }
        write_taxonomy_version(version + 1)
        Souq::TaxonomyCache.reset!

        big = count_queries { get '/api/v1/souq/taxonomy' }
        expect(response).to have_http_status(200)
        # Two visible roots (`vehicles`, `real_estate`) plus the twenty added
        # roots; the inactive root `retired` is never a root of the tree.
        expect(response.parsed_body.fetch('categories').size).to eq(22)

        expect(big.size).to eq(small.size)
        # The whole category tree comes from the snapshot: exactly one query,
        # whatever the number of nodes.
        expect(big.count { |sql| sql.include?('FROM "souq_categories"') }).to eq(1)
        # Locations are read twice with a constant cost: once to build the
        # snapshot labels and once for the public tree (the snapshot only
        # carries `code`/`name_en`/`name_ar`, design section 8.1, while the
        # public view also needs `kind` and the parent links).
        expect(big.count { |sql| sql.include?('FROM "souq_locations"') }).to eq(2)
      end
    end

    describe 'GET /api/v1/souq/markets' do
      it 'lists the active markets and their categories in position order' do
        get '/api/v1/souq/markets'

        expect(response).to have_http_status(200)
        body = response.parsed_body
        expect(body.fetch('taxonomy_version')).to eq(version)
        expect(body.fetch('markets').pluck('code')).to eq(%w(motors property))

        motors = body.fetch('markets').first
        expect(motors).to include('name_en' => 'Motors', 'name_ar' => 'محركات', 'position' => 0)
        expect(motors.fetch('categories').pluck('code')).to eq(%w(vehicles cars))
        expect(motors.fetch('categories').first).to include(
          'code' => 'vehicles', 'name_en' => 'Vehicles', 'name_ar' => 'مركبات',
          'path' => ['vehicles'], 'depth' => 0, 'listable' => false, 'featured' => false
        )
        expect(motors.fetch('categories').last).to include('code' => 'cars', 'featured' => true)
      end

      it 'hides an inactive market and an inactive category linked to an active market' do
        inactive_category = Souq::Category.find_by!(code: 'retired')
        active_market = Souq::Market.find_by!(code: 'property')
        hidden_link = Fabricate(:souq_market_category, market: active_market, category: inactive_category, position: 1)

        get '/api/v1/souq/markets'

        body = response.parsed_body
        expect(body.fetch('markets').pluck('code')).to eq(%w(motors property))
        property = body.fetch('markets').last
        expect(property.fetch('categories').pluck('code')).to eq(%w(real_estate))
        expect(property.fetch('categories').pluck('code')).to_not include(hidden_link.category.code)
      end
    end

    describe 'GET /api/v1/souq/categories' do
      it 'returns the active tree with nested children ordered by position' do
        get '/api/v1/souq/categories'

        expect(response).to have_http_status(200)
        expect(response.parsed_body.fetch('taxonomy_version')).to eq(version)
        tree = response.parsed_body.fetch('categories')
        expect(tree.pluck('code')).to eq(%w(vehicles real_estate))

        vehicles = tree.first
        expect(vehicles.fetch('children').pluck('code')).to eq(%w(cars))
        cars = vehicles.fetch('children').first
        expect(cars.fetch('children').pluck('code')).to eq(%w(toyota nissan))
        expect(cars.fetch('children').pluck('listable')).to eq([true, true])
      end

      it 'excludes an inactive category and its whole subtree' do
        get '/api/v1/souq/categories'

        codes = response.parsed_body.fetch('categories').pluck('code')
        expect(codes).to_not include('retired', 'retired_child')
      end

      it 'serves the subtree under ?root' do
        get '/api/v1/souq/categories', params: { root: 'cars' }

        tree = response.parsed_body.fetch('categories')
        expect(tree.pluck('code')).to eq(%w(cars))
        expect(tree.first.fetch('children').pluck('code')).to eq(%w(toyota nissan))
      end

      it 'answers 404 for an unknown or inactive root' do
        get '/api/v1/souq/categories', params: { root: 'nowhere' }
        expect(response).to have_http_status(404)
        expect(response.parsed_body).to eq('error' => 'Record not found')

        get '/api/v1/souq/categories', params: { root: 'retired' }
        expect(response).to have_http_status(404)
      end

      it 'flattens the tree depth-first with ?flat=true' do
        get '/api/v1/souq/categories', params: { flat: 'true' }

        expect(response.parsed_body.fetch('categories').pluck('code')).to eq(
          %w(vehicles cars toyota nissan real_estate apartments)
        )
      end

      it 'flattens a subtree with ?root and ?flat together' do
        get '/api/v1/souq/categories', params: { root: 'cars', flat: 'true' }

        expect(response.parsed_body.fetch('categories').pluck('code')).to eq(%w(cars toyota nissan))
      end
    end

    describe 'GET /api/v1/souq/categories/:code' do
      it 'returns the category, its breadcrumb and its active children' do
        get '/api/v1/souq/categories/cars'

        expect(response).to have_http_status(200)
        body = response.parsed_body
        expect(body.fetch('taxonomy_version')).to eq(version)
        expect(body.fetch('category')).to eq(
          'code' => 'cars', 'name_en' => 'Cars', 'name_ar' => 'سيارات',
          'path' => %w(vehicles cars), 'depth' => 1, 'listable' => false
        )
        expect(body.fetch('ancestors').pluck('code')).to eq(%w(vehicles))
        expect(body.fetch('children').pluck('code')).to eq(%w(toyota nissan))
      end

      it 'keeps active and listable apart' do
        get '/api/v1/souq/categories/toyota'

        expect(response.parsed_body.fetch('category').fetch('listable')).to be(true)
        expect(response.parsed_body.fetch('category').fetch('code')).to eq('toyota')
      end

      it 'answers 404 for an unknown category' do
        get '/api/v1/souq/categories/nowhere'

        expect(response).to have_http_status(404)
        expect(response.parsed_body).to eq('error' => 'Record not found')
      end

      it 'answers 404 for an inactive category' do
        get '/api/v1/souq/categories/retired'

        expect(response).to have_http_status(404)
      end

      # The visibility flag of a category is its own `active` flag, exactly as
      # the already delivered schema endpoint reads it: an active child of an
      # inactive parent is unreachable in the tree but stays readable by code.
      it 'serves an active category whose parent is inactive, like the schema endpoint' do
        get '/api/v1/souq/categories/retired_child'

        expect(response).to have_http_status(200)
        expect(response.parsed_body.fetch('category').fetch('code')).to eq('retired_child')
      end
    end

    describe 'GET /api/v1/souq/locations' do
      it 'returns the active location tree with kinds and nested children' do
        get '/api/v1/souq/locations'

        expect(response).to have_http_status(200)
        expect(response.parsed_body.fetch('taxonomy_version')).to eq(version)
        tree = response.parsed_body.fetch('locations')
        expect(tree.pluck('code')).to eq(%w(qatar))
        qatar = tree.first
        expect(qatar).to include('code' => 'qatar', 'name_en' => 'Qatar', 'name_ar' => 'قطر', 'kind' => 'region')
        expect(qatar.fetch('children').pluck('code')).to eq(%w(doha al_wakrah))
        expect(qatar.fetch('children').pluck('kind')).to eq(%w(city city))
        doha = qatar.fetch('children').first
        expect(doha.fetch('children').pluck('code')).to eq(%w(the_pearl))
        expect(doha.fetch('children').first.fetch('kind')).to eq('area')
      end

      it 'excludes an inactive location and its whole subtree' do
        get '/api/v1/souq/locations'

        codes = response.parsed_body.fetch('locations').flat_map { |node| flatten_codes(node) }
        expect(codes).to_not include('retired_region', 'retired_city')
      end
    end

    describe 'cache and conditional requests' do
      it 'answers 304 when the client sends the ETag back' do
        get '/api/v1/souq/taxonomy'
        etag = response.headers.fetch('ETag')
        expect(response.headers.fetch('Cache-Control')).to include('public')

        get '/api/v1/souq/taxonomy', headers: { 'If-None-Match' => etag }

        expect(response).to have_http_status(304)
        expect(response.body).to be_empty
      end

      it 'changes the ETag when the taxonomy version changes' do
        get '/api/v1/souq/taxonomy'
        etag = response.headers.fetch('ETag')
        write_taxonomy_version(version + 1)
        Souq::TaxonomyCache.reset!

        get '/api/v1/souq/taxonomy', headers: { 'If-None-Match' => etag }

        expect(response).to have_http_status(200)
        expect(response.headers.fetch('ETag')).to_not eq(etag)
      end

      it 'gives each request variant its own ETag' do
        get '/api/v1/souq/categories'
        nested = response.headers.fetch('ETag')

        get '/api/v1/souq/categories', params: { flat: 'true' }
        flat = response.headers.fetch('ETag')

        expect(flat).to_not eq(nested)

        get '/api/v1/souq/categories', params: { flat: 'true' }, headers: { 'If-None-Match' => flat }
        expect(response).to have_http_status(304)

        get '/api/v1/souq/categories', headers: { 'If-None-Match' => flat }
        expect(response).to have_http_status(200)
      end

      it 'answers conditional requests on the markets, categories and locations endpoints' do
        ['/api/v1/souq/markets', '/api/v1/souq/categories', '/api/v1/souq/categories/cars', '/api/v1/souq/locations'].each do |path|
          get path
          expect(response).to have_http_status(200)
          etag = response.headers.fetch('ETag')

          get path, headers: { 'If-None-Match' => etag }
          expect(response).to have_http_status(304)
        end
      end

      # A version bump must be observed between two real request boundaries,
      # without any manual cache reset: the snapshot lives exactly one render
      # and the process tree is reloaded when the version changed.
      it 'picks up a taxonomy change across two request boundaries without a manual reset' do
        get '/api/v1/souq/categories'
        expect(response.parsed_body.fetch('categories').pluck('code')).to eq(%w(vehicles real_estate))
        stale_etag = response.headers.fetch('ETag')

        Fabricate(:souq_category, code: 'shops', name_en: 'Shops', name_ar: 'متاجر', position: 3)
        write_taxonomy_version(version + 1)

        get '/api/v1/souq/categories', headers: { 'If-None-Match' => stale_etag }

        expect(response).to have_http_status(200)
        expect(response.parsed_body.fetch('taxonomy_version')).to eq(version + 1)
        expect(response.parsed_body.fetch('categories').pluck('code')).to eq(%w(vehicles real_estate shops))
      end
    end

    describe 'the reads never write' do
      it 'issues no INSERT, UPDATE or DELETE and leaves the rows untouched' do
        before_counts = {
          categories: Souq::Category.count,
          markets: Souq::Market.count,
          locations: Souq::Location.count,
          settings: Souq::Setting.count,
        }

        statements = statements_during do
          get '/api/v1/souq/taxonomy'
          get '/api/v1/souq/markets'
          get '/api/v1/souq/categories'
          get '/api/v1/souq/categories/cars'
          get '/api/v1/souq/locations'
        end

        expect(statements.grep(/\A\s*(INSERT|UPDATE|DELETE)\b/i)).to be_empty
        expect(Souq::Category.count).to eq(before_counts[:categories])
        expect(Souq::Market.count).to eq(before_counts[:markets])
        expect(Souq::Location.count).to eq(before_counts[:locations])
        expect(Souq::Setting.count).to eq(before_counts[:settings])
        expect(read_taxonomy_version).to eq(version)
      end
    end
  end

  context 'with an empty taxonomy' do
    before do
      write_taxonomy_version(7)
      Souq::TaxonomyCache.reset!
    end

    it 'serves empty collections instead of failing' do
      get '/api/v1/souq/taxonomy'
      expect(response).to have_http_status(200)
      expect(response.parsed_body).to eq(
        'taxonomy_version' => 7, 'markets' => [], 'categories' => [], 'locations' => []
      )

      get '/api/v1/souq/markets'
      expect(response.parsed_body).to eq('taxonomy_version' => 7, 'markets' => [])

      get '/api/v1/souq/categories'
      expect(response.parsed_body).to eq('taxonomy_version' => 7, 'categories' => [])

      get '/api/v1/souq/categories', params: { flat: 'true' }
      expect(response.parsed_body).to eq('taxonomy_version' => 7, 'categories' => [])

      get '/api/v1/souq/locations'
      expect(response.parsed_body).to eq('taxonomy_version' => 7, 'locations' => [])
    end
  end
end

def flatten_codes(node)
  [node.fetch('code'), *node.fetch('children', []).flat_map { |child| flatten_codes(child) }]
end
