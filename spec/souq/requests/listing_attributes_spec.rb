# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'
require_relative '../support/attributes'
require_relative '../support/schema_reference'

# T11b: the listing attributes are validated against the effective schema of
# the category (Souq::ListingAttributesValidator, T6) on creation and update,
# and a category change is only accepted when the new schema accepts them.
# The reference taxonomy is the one of SOUQ_CATEGORIES_DESIGN.md section 3.4.
RSpec.describe 'SOUQ listing attributes', type: :request do
  include_context 'with API authentication', oauth_scopes: 'read read:statuses write write:statuses'
  include SouqSchemaReference

  let(:version) { 21 }
  let!(:reference) { install_reference_schema }

  let(:sale_car) do
    [
      { code: 'transaction_type', value: 'sale' },
      { code: 'brand', value: 'toyota' },
      { code: 'model', value: 'corolla' },
      { code: 'year', value: 2019 },
      { code: 'mileage_km', value: 85_000 },
    ]
  end

  let(:listing_payload) do
    { category: 'cars', title: 'Toyota Corolla 2019', price_mode: 'fixed', price: '45000.00' }
  end

  before do
    write_taxonomy_version(version)
    Souq::TaxonomyCache.reset!
  end

  def create_listing(attributes, category: 'cars')
    post '/api/v1/souq/listings',
         params: { status: { status: 'Corolla for sale', visibility: 'public' }, listing: listing_payload.merge(category:, attributes:) },
         headers: headers,
         as: :json
  end

  def update_listing(listing, **listing_fields)
    put "/api/v1/souq/listings/#{listing.id}",
        params: { listing: listing_payload.merge(listing_fields) },
        headers: headers,
        as: :json
  end

  def details
    response.parsed_body.fetch('details')
  end

  describe 'POST /api/v1/souq/listings' do
    it 'stores valid attributes and returns them as a list in schema order' do
      create_listing(sale_car.reverse)

      expect(response).to have_http_status(200)
      expect(Souq::Listing.sole.attribute_values).to eq(
        'transaction_type' => 'sale', 'brand' => 'toyota', 'model' => 'corolla', 'year' => 2019, 'mileage_km' => 85_000
      )
      expect(response.parsed_body.dig('souq_listing', 'attributes')).to eq(
        [
          { 'code' => 'transaction_type', 'value' => 'sale' },
          { 'code' => 'year', 'value' => 2019 },
          { 'code' => 'brand', 'value' => 'toyota' },
          { 'code' => 'model', 'value' => 'corolla' },
          { 'code' => 'mileage_km', 'value' => 85_000 },
        ]
      )
    end

    it 'accepts a conditional attribute when its condition holds' do
      create_listing([{ code: 'transaction_type', value: 'rent' }, { code: 'brand', value: 'nissan' }, { code: 'deposit', value: '2000.50' }])

      expect(response).to have_http_status(200)
      expect(Souq::Listing.sole.attribute_values).to include('transaction_type' => 'rent', 'deposit' => a_value)
    end

    it 'answers 422 by attribute code and creates nothing' do
      create_listing(
        [
          { code: 'transaction_type', value: 'rent' },
          { code: 'model', value: 'corolla' },
          { code: 'mileage_km', value: 85_000 },
          { code: 'year', value: 'two thousand' },
          { code: 'colour', value: 'red' },
        ]
      )

      expect(response).to have_http_status(422)
      expect(details).to include(
        'listing.attributes.brand' => ['is required'],
        'listing.attributes.mileage_km' => ['is not allowed while the condition is false'],
        'listing.attributes.year' => ['has the wrong type'],
        'listing.attributes.colour' => ['is not part of the category schema']
      )
      expect(Status.count).to eq(0)
      expect(Souq::Listing.count).to eq(0)
      expect(DistributionWorker.jobs).to be_empty
    end

    it 'refuses a model that does not belong to the chosen brand' do
      create_listing([{ code: 'transaction_type', value: 'sale' }, { code: 'brand', value: 'nissan' }, { code: 'model', value: 'corolla' }])

      expect(response).to have_http_status(422)
      expect(details.fetch('listing.attributes.model')).to eq(['does not belong to the selected parent option'])
    end

    it 'refuses the same attribute given twice' do
      create_listing(sale_car + [{ code: 'year', value: 2020 }])

      expect(response).to have_http_status(422)
      expect(details.fetch('listing.attributes.year')).to eq(['is given more than once'])
      expect(Status.count).to eq(0)
    end

    it 'refuses an entry without a code or a value' do
      create_listing([{ code: 'transaction_type' }])

      expect(response).to have_http_status(422)
      expect(details.fetch('listing.attributes')).to eq(['must be a list of {code, value} objects'])
    end

    it 'applies the restrictions of the category, not of its parent' do
      create_listing([{ code: 'transaction_type', value: 'rent' }, { code: 'year', value: 2019 }], category: 'spare_parts')

      expect(response).to have_http_status(422)
      expect(details).to include(
        'listing.attributes.transaction_type' => ['is not allowed for this category'],
        'listing.attributes.year' => ['is not part of the category schema']
      )
    end
  end

  describe 'PUT /api/v1/souq/listings/:id' do
    let(:listing) do
      create_listing(sale_car)
      Souq::Listing.sole
    end

    it 'keeps the current attributes when the request leaves them out' do
      update_listing(listing, title: 'Corolla, price lowered', price: '43000.00')

      expect(response).to have_http_status(200)
      expect(listing.reload.attribute_values).to include('brand' => 'toyota', 'mileage_km' => 85_000)
    end

    it 'replaces the attributes when the request carries them' do
      update_listing(listing, attributes: sale_car.map { |entry| entry[:code] == 'mileage_km' ? entry.merge(value: 90_000) : entry })

      expect(response).to have_http_status(200)
      expect(listing.reload.attribute_values).to include('mileage_km' => 90_000)
    end

    it 'refuses a switch from sale to rent that keeps the mileage' do
      update_listing(listing, attributes: sale_car.map { |entry| entry[:code] == 'transaction_type' ? entry.merge(value: 'rent') : entry })

      expect(response).to have_http_status(422)
      expect(details.fetch('listing.attributes.mileage_km')).to eq(['is not allowed while the condition is false'])
      expect(listing.reload.attribute_values).to include('transaction_type' => 'sale')
    end

    it 'refuses a category change the current attributes do not fit and lists them' do
      update_listing(listing, category: 'spare_parts')

      expect(response).to have_http_status(422)
      expect(details.keys).to contain_exactly(
        'listing.attributes.brand', 'listing.attributes.model', 'listing.attributes.mileage_km', 'listing.attributes.year'
      )
      expect(listing.reload.category_code).to eq('cars')
    end

    it 'changes the category together with attributes that fit the new schema' do
      update_listing(listing, category: 'spare_parts', attributes: [{ code: 'transaction_type', value: 'sale' }])

      expect(response).to have_http_status(200)
      expect(listing.reload).to have_attributes(category_code: 'spare_parts', attribute_values: { 'transaction_type' => 'sale' })
    end

    it 'adds the hashtag of the new category to the status text' do
      reference[:spare_parts].update!(hashtag: 'spareparts')
      Souq::TaxonomyCache.reset!

      update_listing(listing, category: 'spare_parts', attributes: [{ code: 'transaction_type', value: 'sale' }])

      expect(response).to have_http_status(200)
      expect(listing.status.reload.text).to eq('Corolla for sale #spareparts')
      expect(listing.status.tags.map(&:name)).to contain_exactly('spareparts')
    end
  end
end
