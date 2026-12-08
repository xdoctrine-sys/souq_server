# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('engines', 'souq', 'lib', 'souq', 'bench')
require_relative 'support/taxonomy'
require_relative 'support/taxonomy_cache'

RSpec.describe Souq::Bench do
  it 'refuses to seed or measure in production' do
    expect { described_class.seed!(10, environment: 'production') }.to raise_error(ArgumentError, /forbidden in production/)
    expect { described_class.explain(environment: 'production') }.to raise_error(ArgumentError, /forbidden in production/)
    expect(Souq::Listing.count).to eq(0)
  end

  it 'seeds listings the search can find' do
    write_taxonomy_version(41)
    Souq::TaxonomyCache.reset!
    vehicles = Fabricate(:souq_category, code: 'vehicles')
    Fabricate(:souq_category, code: 'vehicles__cars', parent: vehicles)

    described_class.seed!(30, output: StringIO.new)

    expect(Souq::Listing.count).to eq(30)
    page = Souq::Search::Listings.call({ 'category' => 'vehicles', 'limit' => '40', 'include_reserved' => 'true' })
    expect(page.status_ids.size).to eq(30)
  end
end
