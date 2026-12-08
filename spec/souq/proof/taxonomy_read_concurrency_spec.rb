# frozen_string_literal: true

require 'rails_helper'
require 'timeout'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'
require_relative '../support/taxonomy_document'

# T4 — coherence of the public taxonomy read under a concurrent committed write.
#
# A single public response is composed from two sources that are not read in the
# same transaction: the immutable TaxonomyCache snapshot (which carries the
# taxonomy version and the category tree) and fresh SQL reads (markets, market
# links, locations). A real write committed between the two can therefore be
# observed as a response that mixes state A (version N) with state B (version
# N+1). This proof drives the real request path across such a commit, placed
# with an explicit barrier — not a sleep — between the snapshot acquisition and
# the complementary reads, and asserts the response is *entirely* A or
# *entirely* B: content, version and relations all describe one state.
RSpec.describe 'SOUQ public taxonomy read under a concurrent committed write',
               if: ENV['SOUQ_COMMIT_PROOF'] == '1', type: :request, use_transactional_tests: false do
  let(:version_a) { 50 }
  let(:workers) { [] }
  let!(:account) { Fabricate(:account) }

  before do
    create_state_a
    Souq::TaxonomyCache.reset!
    Souq::Current.reset
  end

  after do
    workers.each { |worker| worker.join(10) }
    # Delete only the rows this example created, like every real-commit proof
    # (never a DatabaseCleaner.clean nor a seed reload).
    Souq::MarketCategory.where(market_id: Souq::Market.where(code: 'motors').select(:id)).delete_all
    Souq::Market.where(code: 'motors').delete_all
    Souq::Location.where(code: coded_locations).delete_all
    Souq::Category.where(code: coded_categories).order(depth: :desc).each(&:destroy!)
    Souq::AuditLog.where(account_id: account.id).delete_all
    account.destroy!
    clear_taxonomy_version
    Souq::TaxonomyCache.reset!
    Souq::Current.reset
  end

  describe 'GET /api/v1/souq/taxonomy across a committed write' do
    it 'serves one coherent state with a cold process tree' do
      commit_state_b_after_snapshot

      body = taxonomy_body

      expect_coherent_taxonomy(body)
    end

    it 'serves one coherent state with a warm process tree' do
      Souq::TaxonomyCache.snapshot # warm the process tree at version A
      Souq::Current.reset
      commit_state_b_after_snapshot

      body = taxonomy_body

      expect_coherent_taxonomy(body)
    end

    it 'reflects the committed state on the next request' do
      commit_state_b_after_snapshot
      taxonomy_body

      Souq::Current.reset
      body = taxonomy_body

      expect(body.fetch('taxonomy_version')).to eq(version_a + 1)
      expect_coherent_taxonomy(body)
    end
  end

  describe 'the other read endpoints across a committed write' do
    it 'serves one coherent state on /markets' do
      commit_state_b_after_snapshot

      get '/api/v1/souq/markets'
      expect(response).to have_http_status(200)

      body = response.parsed_body
      expect_coherent(
        version_marker(body.fetch('taxonomy_version')),
        version: body.fetch('taxonomy_version'),
        market: deep_name(body.fetch('markets'), 'motors'),
        category: deep_name(body.fetch('markets'), 'cars'),
        location: nil
      )
    end

    it 'serves one coherent state on /locations' do
      commit_state_b_after_snapshot

      get '/api/v1/souq/locations'
      expect(response).to have_http_status(200)

      body = response.parsed_body
      expect_coherent(
        version_marker(body.fetch('taxonomy_version')),
        version: body.fetch('taxonomy_version'),
        market: nil,
        category: nil,
        location: deep_name(body.fetch('locations'), 'doha')
      )
    end
  end

  describe 'conditional requests across a committed write' do
    it 'never answers 304 for an ETag that no longer matches the current state' do
      get '/api/v1/souq/taxonomy'
      expect(response).to have_http_status(200)
      expect(response.parsed_body.fetch('taxonomy_version')).to eq(version_a)
      state_a_etag = response.headers.fetch('ETag')

      outcome = result(worker { write_state_b! })
      raise outcome if outcome.is_a?(Exception)

      Souq::Current.reset

      # The state changed: the old ETag must not be accepted as current.
      get '/api/v1/souq/taxonomy', headers: { 'If-None-Match' => state_a_etag }
      expect(response).to have_http_status(200)
      expect(response.parsed_body.fetch('taxonomy_version')).to eq(version_a + 1)
      expect_coherent_taxonomy(response.parsed_body)
      state_b_etag = response.headers.fetch('ETag')
      expect(state_b_etag).to_not eq(state_a_etag)

      # An ETag that matches the current state still allows a 304.
      get '/api/v1/souq/taxonomy', headers: { 'If-None-Match' => state_b_etag }
      expect(response).to have_http_status(304)
      expect(response.body).to be_empty
    end
  end

  # --- assertions -----------------------------------------------------------

  def taxonomy_body
    get '/api/v1/souq/taxonomy'
    expect(response).to have_http_status(200)
    response.parsed_body
  end

  def coded_categories
    %w(vehicles cars)
  end

  def coded_locations
    %w(qatar doha)
  end

  def expect_coherent_taxonomy(body)
    expect_coherent(
      version_marker(body.fetch('taxonomy_version')),
      version: body.fetch('taxonomy_version'),
      market: deep_name(body.fetch('markets'), 'motors'),
      location: deep_name(body.fetch('locations'), 'doha'),
      category: deep_name(body.fetch('categories'), 'cars')
    )
  end

  # The whole point: every content marker must describe the same state as the
  # version label. A state can be A or B, but the response may not mix them.
  def expect_coherent(version_state, version:, market:, location:, category:)
    states = {
      version: version_state,
      market: marker(market),
      location: marker(location),
      category: marker(category),
    }.compact
    expect(states.values.uniq).to eq([version_state]),
                                  "mixed state: #{states.inspect} (taxonomy_version=#{version})"
  end

  def version_marker(version)
    return :a if version == version_a
    return :b if version == version_a + 1

    :unknown
  end

  def marker(name)
    return nil if name.nil?

    name.end_with?(' B') ? :b : :a
  end

  def deep_name(nodes, code)
    nodes.each do |node|
      return node.fetch('name_en') if node.fetch('code') == code

      found = deep_name(node.fetch('children', []), code)
      return found if found
    end
    nil
  end

  # --- state A and the committed write to state B ---------------------------

  def create_state_a
    vehicles = Fabricate(:souq_category, code: 'vehicles', name_en: 'Vehicles A', name_ar: 'مركبات',
                                         position: 0, listable: false)
    cars = Fabricate(:souq_category, code: 'cars', name_en: 'Cars A', name_ar: 'سيارات',
                                     parent: vehicles, position: 0, listable: true)
    motors = Fabricate(:souq_market, code: 'motors', name_en: 'Motors A', name_ar: 'محركات', position: 0)
    Fabricate(:souq_market_category, market: motors, category: cars, position: 0)
    qatar = Fabricate(:souq_location, code: 'qatar', name_en: 'Qatar A', name_ar: 'قطر',
                                      kind: 'region', position: 0)
    Fabricate(:souq_location, code: 'doha', name_en: 'Doha A', name_ar: 'الدوحة',
                              kind: 'city', parent: qatar, position: 0)
    write_taxonomy_version(version_a)
  end

  # One real transaction on a second connection, using the same write path as
  # the operator import (categories, markets, links and the single version
  # increment) plus a real location update, so state B differs from state A in
  # all three families at once.
  def write_state_b!
    document = Souq::Taxonomy::Document.new(state_b_document)
    ApplicationRecord.transaction do
      Souq::Taxonomy::Importer.call(document: document, account: account)
      Souq::Location.find_by!(code: 'doha').update!(name_en: 'Doha B')
    end
  end

  def state_b_document
    taxonomy_document(
      categories: [
        taxonomy_category('vehicles', name_en: 'Vehicles B', position: 0, listable: false),
        taxonomy_category('cars', parent_code: 'vehicles', name_en: 'Cars B', position: 0),
      ],
      markets: [taxonomy_market('motors', name_en: 'Motors B', categories: ['cars'], position: 0)]
    )
  end

  # --- explicit concurrency barrier -----------------------------------------

  # Places the real commit exactly between the snapshot acquisition and the
  # complementary SQL reads: the barrier is an explicit hook on the snapshot
  # build, never a sleep.
  def commit_state_b_after_snapshot
    committed = false
    allow(Souq::TaxonomyCache).to receive(:build_snapshot).and_wrap_original do |original|
      snapshot = original.call
      unless committed
        committed = true
        outcome = result(worker { write_state_b! })
        raise outcome if outcome.is_a?(Exception)
      end
      snapshot
    end
  end

  def worker
    thread = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        yield
      ensure
        Souq::Current.reset
      end
    rescue => e
      e
    end
    workers << thread
    thread
  end

  def result(thread)
    Timeout.timeout(15) { thread.value }
  end
end
