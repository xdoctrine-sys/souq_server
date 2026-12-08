# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_document'

RSpec.describe Souq::Taxonomy::Document do
  def invalid(document)
    described_class.new(document)
    raise 'the document was accepted'
  rescue Souq::Taxonomy::InvalidDocumentError => e
    e.details
  end

  it 'accepts the reference tree and exposes its codes' do
    document = described_class.new(reference_document)
    expect(document.format_version).to eq(1)
    expect(document.category_codes).to eq(%w(vehicles vehicles__cars vehicles__cars__spare_parts services))
    expect(document.market_codes).to eq(['motors'])
  end

  it 'rejects an envelope that is not a valid object, version included' do
    expect { described_class.new([]) }.to raise_error(Souq::Taxonomy::InvalidDocumentError)
    expect(invalid(reference_document(format_version: 2))).to have_key('format_version')
    expect(invalid(reference_document(taxonomy_version: 0))).to have_key('taxonomy_version')
  end

  it 'rejects unknown and missing keys instead of guessing them' do
    with_extra = taxonomy_category('vehicles').merge('unexpected' => 1)
    expect(invalid(taxonomy_document(markets: [], categories: [with_extra]))).to include('categories[0]')
    missing = taxonomy_category('vehicles').except('hashtag')
    expect(invalid(taxonomy_document(markets: [], categories: [missing]))).to include('categories[0]')
  end

  it 'rejects a malformed code and a label that needs cleaning' do
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('Cars')]))).to include('categories[0].code')
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', name_en: 'Cars &amp; Co')]))).to include('categories[0].name_en')
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', name_ar: ' سيارات')]))).to include('categories[0].name_ar')
  end

  it 'rejects a hashtag Mastodon would refuse' do
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', hashtag: 'residential-properties')]))).to include('categories[0].hashtag')
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', hashtag: 'Cars')]))).to include('categories[0].hashtag')
  end

  it 'rejects a color the database would refuse, so a dry run cannot pass it' do
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', color: 'red')]))).to include('categories[0].color')
    expect(invalid(taxonomy_document(markets: [], categories: [taxonomy_category('cars', color: '#12345')]))).to include('categories[0].color')

    market = taxonomy_market('motors', color: 'rgb(1,2,3)')
    expect(invalid(taxonomy_document(markets: [market], categories: [taxonomy_category('cars')]))).to include('markets[0].color')
  end

  it 'accepts a well-formed hex color and a null color' do
    expect { described_class.new(taxonomy_document(markets: [], categories: [taxonomy_category('cars', color: '#A1b2C3')])) }.to_not raise_error
    expect { described_class.new(taxonomy_document(markets: [], categories: [taxonomy_category('cars', color: nil)])) }.to_not raise_error
  end

  it 'rejects unknown parents, cycles and a depth beyond three' do
    orphan = taxonomy_category('cars', parent_code: 'unknown')
    expect(invalid(taxonomy_document(markets: [], categories: [orphan]))).to include('categories[cars].parent_code')

    cycle = [taxonomy_category('cycle_a', parent_code: 'cycle_b'), taxonomy_category('cycle_b', parent_code: 'cycle_a')]
    expect(invalid(taxonomy_document(markets: [], categories: cycle)).keys).to contain_exactly('categories[cycle_a]', 'categories[cycle_b]')

    chain = (0..4).map { |index| taxonomy_category("level_#{index}", parent_code: index.zero? ? nil : "level_#{index - 1}") }
    expect(invalid(taxonomy_document(markets: [], categories: chain))).to include('categories[level_4]')
  end

  it 'rejects duplicate codes, duplicate positions and an unknown market link' do
    duplicate_code = [taxonomy_category('cars'), taxonomy_category('cars', position: 1)]
    expect(invalid(taxonomy_document(markets: [], categories: duplicate_code))).to include('categories')

    duplicate_position = [taxonomy_category('cars'), taxonomy_category('bikes')]
    expect(invalid(taxonomy_document(markets: [], categories: duplicate_position))).to include('categories')

    market = taxonomy_market('motors', categories: ['unknown'])
    expect(invalid(taxonomy_document(markets: [market], categories: [taxonomy_category('cars')]))).to include('markets[motors].categories')
  end

  it 'collects every problem in one pass instead of failing one at a time' do
    details = invalid(taxonomy_document(markets: [], categories: [taxonomy_category('Cars', name_en: '')]))
    expect(details.keys).to contain_exactly('categories[0].code', 'categories[0].name_en')
  end

  it 'reads an absent locations or attributes section as an empty list' do
    raw = reference_document.except('locations', 'attributes')
    document = described_class.new(raw)
    expect(document.locations).to eq([])
    expect(document.attributes).to eq([])
  end

  it 'accepts a location tree and exposes its codes' do
    document = described_class.new(reference_document(locations: [
                                                        taxonomy_location('doha'),
                                                        taxonomy_location('doha__west_bay', parent_code: 'doha'),
                                                        taxonomy_location('doha__west_bay__tower', parent_code: 'doha__west_bay', kind: 'area'),
                                                      ]))
    expect(document.location_codes).to eq(%w(doha doha__west_bay doha__west_bay__tower))
  end

  it 'rejects unknown location parents, a misplaced kind and a depth beyond two' do
    details = invalid(reference_document(locations: [
                                           taxonomy_location('doha'),
                                           taxonomy_location('lost', parent_code: 'nowhere'),
                                           taxonomy_location('a1', parent_code: 'doha'),
                                           taxonomy_location('a2', parent_code: 'a1', kind: 'area'),
                                           taxonomy_location('a3', parent_code: 'a2', kind: 'area'),
                                           taxonomy_location('root_city', kind: 'city'),
                                           taxonomy_location('child_region', parent_code: 'doha', kind: 'region'),
                                         ]))
    expect(details).to include(
      'locations[lost].parent_code' => ['is unknown in this document'],
      'locations[a3]' => ['exceeds maximum depth 2'],
      'locations[root_city].kind' => ['must be region for a root'],
      'locations[child_region].kind' => ['must be city or area below a root']
    )
  end

  it 'rejects malformed attribute definitions, options and rules in one pass' do
    details = invalid(reference_document(attributes: [
                                           taxonomy_attribute('color', data_type: 'colour'),
                                           taxonomy_attribute('notes', data_type: 'text', min_value: 1, options: [taxonomy_option('aa')]),
                                           taxonomy_attribute('year', data_type: 'integer', min_value: 10, max_value: 1,
                                                                      rules: [taxonomy_rule('vehicles', mode: 'disable', required: true), taxonomy_rule('vehicles')]),
                                         ]))
    expect(details).to include(
      'attributes[0].data_type' => [a_string_starting_with('must be one of')],
      'attributes[1].min_value' => ['is only available for numeric types'],
      'attributes[1].options' => ['are only available for option types'],
      'attributes[2].max_value' => ['must be at least min_value'],
      'attributes[2].rules[0]' => [a_string_starting_with('must leave required')],
      'attributes[2].rules' => ['has duplicate category vehicles']
    )
  end

  it 'rejects a rule on an unknown category and a dependent option without a valid parent' do
    details = invalid(reference_document(attributes: [
                                           taxonomy_attribute('brand', data_type: 'single_option', options: [taxonomy_option('toyota')]),
                                           taxonomy_attribute('model', data_type: 'single_option', depends_on: 'brand',
                                                                       options: [taxonomy_option('camry', parent_code: 'honda'), taxonomy_option('corolla', parent_code: 'toyota')],
                                                                       rules: [taxonomy_rule('boats')]),
                                           taxonomy_attribute('trim', data_type: 'single_option', depends_on: 'model'),
                                         ]))
    expect(details).to eq(
      'attributes[model].options[camry].parent_code' => ['must name an option of brand'],
      'attributes[model].rules[boats].category' => ['is unknown in this document'],
      'attributes[trim].depends_on' => ['must not depend on another definition']
    )
  end

  it 'reports unparsable JSON as a document problem' do
    Tempfile.create(['taxonomy', '.json']) do |file|
      file.write('{ not json')
      file.flush
      expect { described_class.load(file.path) }
        .to raise_error(Souq::Taxonomy::InvalidDocumentError) { |error| expect(error.details).to have_key('format') }
    end
  end
end
