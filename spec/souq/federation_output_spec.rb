# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/taxonomy'
require_relative 'support/taxonomy_cache'

# F1 (design section 10.1): the Note of a status with a local listing carries
# `souq:listing`, and a listing-only change is sent as an Update.
RSpec.describe Souq::Federation do
  let(:account) { Fabricate(:account) }
  let!(:vehicles) { Fabricate(:souq_category, code: 'vehicles') }
  let!(:cars) { Fabricate(:souq_category, code: 'cars', parent: vehicles) }
  let!(:doha) { Fabricate(:souq_location, code: 'doha', name_en: 'Doha', name_ar: 'الدوحة', kind: 'region') }
  let(:status) { Fabricate(:status, account: account, visibility: :public) }
  let(:namespace) { "https://#{Rails.configuration.x.local_domain}/ns/souq#" }

  let!(:listing) do
    Fabricate(:souq_listing, status: status, account: account, category: cars, category_code: 'cars', title: 'Land Cruiser',
                             price_mode: 'negotiable', price_minor: 14_500_000, currency: 'QAR', location: doha,
                             attribute_values: { 'year' => 2019, 'brand' => 'toyota' })
  end

  before do
    write_taxonomy_version(12)
    Souq::TaxonomyCache.reset!
  end

  def note_json(record = status)
    serialized_record_json(record.reload, ActivityPub::NoteSerializer, adapter: ActivityPub::Adapter)
  end

  def souq_context(json)
    Array.wrap(json['@context']).find { |entry| entry.is_a?(Hash) && entry.key?('souqListing') }
  end

  it 'adds the listing to the Note under the souq:listing term' do
    json = note_json

    expect(json['souqListing']).to match(
      'category' => 'cars',
      'title' => 'Land Cruiser',
      'price' => { 'mode' => 'negotiable', 'amount' => '145000.00', 'currency' => 'QAR', 'period' => 'once' },
      'location' => { 'country' => 'QA', 'code' => 'doha', 'nameEn' => 'Doha', 'nameAr' => 'الدوحة' },
      'attributes' => contain_exactly({ 'code' => 'year', 'value' => 2019 }, { 'code' => 'brand', 'value' => 'toyota' }),
      'state' => 'active',
      'expiresAt' => nil,
      'taxonomyVersion' => 12
    )
    expect(souq_context(json)).to include('souq' => namespace, 'souqListing' => 'souq:listing')
    expect(Array.wrap(json['@context']).first).to eq('https://www.w3.org/ns/activitystreams')
  end

  it 'keeps the Mastodon context extensions next to the SUQ term' do
    expect(souq_context(note_json)).to include('sensitive' => 'as:sensitive', 'ostatus' => 'http://ostatus.org#')
  end

  it 'declares the term in the Create activity sent to other servers' do
    json = serialized_record_json(status.reload, ActivityPub::CreateNoteSerializer, adapter: ActivityPub::Adapter)

    expect(json.dig('object', 'souqListing', 'title')).to eq 'Land Cruiser'
    expect(souq_context(json)).to include('souq' => namespace)
  end

  it 'leaves a status without listing unchanged' do
    other = Fabricate(:status, account: account)
    json = note_json(other)

    expect(json).to_not have_key('souqListing')
    expect(souq_context(json)).to be_nil
    expect(json.to_s).to_not include('souq')
  end

  it 'uses the configured namespace' do
    configuration = Souq::Configuration.new('SOUQ_FEDERATION_NAMESPACE' => 'https://suq.example/ns#')
    allow(Souq).to receive(:configuration).and_return(configuration)

    expect(souq_context(note_json)).to include('souq' => 'https://suq.example/ns#')
  end

  it 'sends nothing when federation is turned off' do
    allow(Souq).to receive(:configuration).and_return(Souq::Configuration.new('SOUQ_FEDERATION_ENABLED' => 'false'))

    expect(note_json).to_not have_key('souqListing')
  end

  it 'never sends a remote listing again' do
    peer = Souq::Peer.create!(domain: 'kw.example', country_code: 'KW', currency: 'KWD')
    remote_status = Fabricate(:status, account: Fabricate(:account, domain: 'kw.example'), uri: 'https://kw.example/statuses/1', local: false)
    Fabricate(:souq_listing, status: remote_status, category: cars, category_code: 'cars', local: false, peer: peer, currency: 'KWD')

    expect(described_class.outbound_listing(remote_status.reload)).to be_nil
  end

  describe 'a listing-only change' do
    it 'is sent as an Update of the status with the new state' do
      freeze_time do
        Souq::Listings::ChangeState.call(listing, 'sold')

        expect(ActivityPub::StatusUpdateDistributionWorker).to have_enqueued_sidekiq_job(status.id, { 'updated_at' => Time.now.utc.iso8601 })
        expect(DistributionWorker).to have_enqueued_sidekiq_job(status.id, { 'update' => true, 'skip_notifications' => true })
      end

      update = serialized_record_json(status.reload, ActivityPub::UpdateNoteSerializer, adapter: ActivityPub::Adapter, options: { updated_at: Time.now.utc.iso8601 })
      expect(update['type']).to eq 'Update'
      expect(update.dig('object', 'souqListing', 'state')).to eq 'sold'
      expect(souq_context(update)).to include('souqListing' => 'souq:listing')
    end

    it 'is sent after a moderation' do
      moderator = Fabricate(:admin_user).account
      Souq::Admin::ModerateListing.new.call(account: moderator, listing: listing, state: 'hidden')

      expect(ActivityPub::StatusUpdateDistributionWorker).to have_enqueued_sidekiq_job(status.id, hash_including('updated_at'))
    end

    it 'is not sent to other servers when federation is off' do
      allow(Souq).to receive(:configuration).and_return(Souq::Configuration.new('SOUQ_FEDERATION_ENABLED' => 'false'))
      described_class.refresh!(status.id)

      expect(ActivityPub::StatusUpdateDistributionWorker).to_not have_enqueued_sidekiq_job(status.id, anything)
      expect(DistributionWorker).to have_enqueued_sidekiq_job(status.id, hash_including('update' => true))
    end
  end
end
