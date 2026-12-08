# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'
require_relative '../support/taxonomy_document'
require_relative '../support/attributes'
require_relative '../support/schema_reference'

# The `locations` and `attributes` sections follow the same import contract as
# the categories: matched by code, absent codes deactivated and never deleted,
# one transaction, a dry run that writes nothing and an idempotent re-import.
RSpec.describe Souq::Taxonomy::Importer do
  include SouqSchemaReference

  let!(:account) { Fabricate(:account) }

  def import(raw, dry_run: false)
    described_class.call(document: Souq::Taxonomy::Document.new(raw), account: account, dry_run: dry_run)
  end

  def snapshot
    [
      Souq::Location.order(:id).pluck(:id, :code, :parent_id, :ancestor_ids, :depth, :kind, :position, :active),
      Souq::AttributeDefinition.order(:id).pluck(:id, :code, :data_type, :min_value, :max_value, :depends_on_id, :active),
      Souq::AttributeOption.order(:id).pluck(:id, :definition_id, :code, :parent_option_id, :position, :active),
      Souq::CategoryAttribute.order(:id).pluck(:id, :category_id, :definition_id, :mode, :required, :config, :condition),
      read_taxonomy_version,
      Souq::AuditLog.count,
    ]
  end

  def schema(code)
    Souq::TaxonomyCache.reset!
    Souq::TaxonomyCache.schema(code)
  end

  def locations
    [
      taxonomy_location('doha', position: 0),
      taxonomy_location('doha__west_bay', parent_code: 'doha', position: 0),
      taxonomy_location('al_rayyan', position: 1),
      taxonomy_location('al_rayyan__muaither', parent_code: 'al_rayyan', position: 0),
    ]
  end

  def attributes
    [
      taxonomy_attribute('year', data_type: 'integer', min_value: 1960, max_value: 2027, filter_widget: 'range',
                                 rules: [taxonomy_rule('vehicles__cars', required: true)]),
      taxonomy_attribute('area_sqm', data_type: 'decimal', min_value: 1, max_value: 1_000_000, unit: 'm²', position: 1,
                                     rules: [taxonomy_rule('services')]),
      taxonomy_attribute('condition', data_type: 'single_option', position: 2,
                                      options: [taxonomy_option('new'), taxonomy_option('used', position: 1)],
                                      rules: [
                                        taxonomy_rule('vehicles', required: true),
                                        taxonomy_rule('vehicles__cars__spare_parts', mode: 'override', required: false),
                                      ]),
    ]
  end

  def full_document(**overrides)
    reference_document(locations: locations, attributes: attributes, **overrides)
  end

  it 'creates locations, definitions, options and rules, then resolves the schema' do
    report = import(full_document)

    expect(report.locations.created).to eq(%w(doha doha__west_bay al_rayyan al_rayyan__muaither))
    expect(report.attributes.created).to eq(%w(year area_sqm condition))
    expect(report.options.created).to eq(%w(condition.new condition.used))
    expect(report.rules.added).to contain_exactly(%w(vehicles__cars year), %w(services area_sqm), %w(vehicles condition), %w(vehicles__cars__spare_parts condition))

    doha = Souq::Location.find_by!(code: 'doha')
    west_bay = Souq::Location.find_by!(code: 'doha__west_bay')
    expect(doha).to be_region
    expect(west_bay).to have_attributes(parent: doha, ancestor_ids: [doha.id], depth: 1, kind: 'city')

    year = Souq::AttributeDefinition.find_by!(code: 'year')
    expect(year).to have_attributes(data_type: 'integer', min_value: 1960, max_value: 2027, filter_widget: 'range')

    schema = schema('vehicles__cars__spare_parts')
    expect(schema.attributes.map { |entry| [entry[:code], entry[:required]] }).to eq([['year', true], ['condition', false]])
    cars = schema('vehicles__cars')
    expect(cars.attributes.map { |entry| [entry[:code], entry[:required]] }).to eq([['year', true], ['condition', true]])
  end

  it 'is idempotent and writes nothing the second time' do
    import(full_document)
    before = snapshot

    report = import(full_document)

    expect(report).to_not be_changed
    expect(report.locations.unchanged.size).to eq(4)
    expect(report.attributes.unchanged).to eq(%w(year area_sqm condition))
    expect(report.options.unchanged).to eq(%w(condition.new condition.used))
    expect(report.rules.to_h.values).to all(be_empty)
    expect(snapshot).to eq(before)
  end

  it 'computes the report in a dry run and writes nothing' do
    before = snapshot

    report = import(full_document, dry_run: true)

    expect(report.locations.created.size).to eq(4)
    expect(report.attributes.created.size).to eq(3)
    expect(snapshot).to eq(before)
  end

  it 'deactivates absent locations, definitions and options and removes undeclared rules' do
    import(full_document)

    changed = full_document(
      locations: locations.first(2),
      attributes: [
        attributes.first.merge('rules' => []),
        attributes.last.merge('options' => [taxonomy_option('new')]),
      ]
    )
    report = import(changed)

    expect(report.locations.deactivated).to eq(%w(al_rayyan al_rayyan__muaither))
    expect(report.attributes.deactivated).to eq(['area_sqm'])
    expect(report.options.deactivated).to eq(['condition.used'])
    expect(report.rules.removed).to eq([%w(vehicles__cars year)])

    expect(Souq::Location.find_by!(code: 'al_rayyan__muaither')).to_not be_active
    expect(Souq::AttributeDefinition.find_by!(code: 'area_sqm')).to_not be_active
    expect(Souq::AttributeOption.find_by!(code: 'used')).to_not be_active
    # The rule of a definition the document no longer lists is kept, inert.
    expect(Souq::CategoryAttribute.joins(:definition).where(definition: { code: 'area_sqm' })).to exist
    expect(Souq::CategoryAttribute.joins(:definition).where(definition: { code: 'year' })).to_not exist
  end

  it 'moves a location, rewriting the ancestry of an absent descendant too' do
    import(full_document(locations: locations + [taxonomy_location('doha__west_bay__tower', parent_code: 'doha__west_bay', kind: 'area')]))

    moved = locations.map { |entry| entry['code'] == 'doha__west_bay' ? entry.merge('parent_code' => 'al_rayyan') : entry }
    report = import(full_document(locations: moved))

    expect(report.locations.updated).to eq(['doha__west_bay'])
    west_bay = Souq::Location.find_by!(code: 'doha__west_bay')
    tower = Souq::Location.find_by!(code: 'doha__west_bay__tower')
    al_rayyan = Souq::Location.find_by!(code: 'al_rayyan')
    expect(west_bay.ancestor_ids).to eq([al_rayyan.id])
    expect(tower).to have_attributes(ancestor_ids: [al_rayyan.id, west_bay.id], active: false)
  end

  it 'refuses a rule that names an option the same document deactivates' do
    import(full_document)
    before = snapshot

    restricted = attributes.last.merge(
      'options' => [taxonomy_option('new')],
      'rules' => [taxonomy_rule('vehicles', config: { 'allowed_option_codes' => ['used'] })]
    )
    expect { import(full_document(attributes: [*attributes.first(2), restricted])) }
      .to raise_error(Souq::Schema::RuleError) { |error| expect(error.issues.map(&:code)).to include('inactive_option') }
    expect(snapshot).to eq(before)
  end

  it 'round trips the reference schema, dependent options and conditions included' do
    install_reference_schema
    # The fixture leaves every category at position 0; a document needs a
    # distinct position within each parent.
    Souq::Category.order(:id).each_with_index { |category, index| category.update!(position: index) }
    Souq::Location.create!(code: 'doha', name_en: 'Doha', name_ar: 'الدوحة', kind: :region)

    exported = Souq::Taxonomy::Exporter.call
    expect(exported['attributes'].pluck('code')).to include('brand', 'model')
    expect(exported['locations'].pluck('code')).to eq(['doha'])

    before = snapshot
    report = import(exported)

    expect(report).to_not be_changed
    expect(snapshot).to eq(before)
  end

  it 'imports the Qatar document with a valid schema for every category, twice without difference' do
    document = Souq::Taxonomy::Document.load(Souq::Engine.root.join('db', 'taxonomy', 'qa.json'))

    first = described_class.call(document: document, account: account)
    second = described_class.call(document: document, account: account)

    expect(first.locations.created.size).to eq(63)
    expect(first.attributes.created.size).to eq(20)
    expect(second).to_not be_changed
    expect(import(Souq::Taxonomy::Exporter.call)).to_not be_changed

    toyota = schema('vehicles__cars__toyota')
    expect(toyota.attributes.select { |entry| entry[:required] }.pluck(:code)).to eq(%w(year mileage_km condition))
    towers = schema('real_estate__residential_properties_for_rent__building_towers')
    expect(towers.attributes.pluck(:code)).to eq(%w(bedrooms bathrooms area_sqm furnishing bills_included))
    expect(towers.attributes.find { |entry| entry[:code] == 'bedrooms' }[:required]).to be(false)
  end
end
