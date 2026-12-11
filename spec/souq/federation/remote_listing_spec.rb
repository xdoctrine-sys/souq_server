# frozen_string_literal: true

require 'rails_helper'
require_relative '../support/taxonomy'
require_relative '../support/taxonomy_cache'

# F2 (design section 10.2): read back a peer's Note into a remote listing.
RSpec.describe Souq::Federation::RemoteListing do
  let!(:vehicles) { Fabricate(:souq_category, code: 'vehicles', name_en: 'Vehicles', name_ar: 'مركبات') }
  let!(:cars) { Fabricate(:souq_category, code: 'cars', name_en: 'Cars', name_ar: 'سيارات', parent: vehicles) }
  let!(:peer) { Souq::Peer.create!(domain: 'KW.example', country_code: 'kw', currency: 'KWD') }
  let(:remote_account) { Fabricate(:account, domain: 'kw.example', username: 'seller', uri: 'https://kw.example/users/seller') }
  let(:uri) { 'https://kw.example/users/seller/statuses/1' }
  let(:status) { Fabricate(:status, account: remote_account, uri: uri, url: uri, local: false, visibility: :public, text: 'Land Cruiser #cars') }

  let(:payload) do
    {
      'category' => 'cars',
      'title' => 'Land Cruiser 2019',
      'price' => { 'mode' => 'fixed', 'amount' => '4500.250', 'currency' => 'KWD', 'period' => 'once' },
      'location' => { 'country' => 'KW', 'code' => 'hawalli', 'nameEn' => 'Hawalli', 'nameAr' => 'حولي' },
      'attributes' => [{ 'code' => 'year', 'value' => 2019 }, { 'code' => 'brand', 'value' => 'toyota' }],
      'state' => 'active',
      'expiresAt' => nil,
      'taxonomyVersion' => 4,
    }
  end

  let(:note) do
    {
      '@context' => ['https://www.w3.org/ns/activitystreams', { 'souq' => 'https://kw.example/ns/souq#', 'souqListing' => 'souq:listing' }],
      'id' => uri,
      'type' => 'Note',
      'attributedTo' => remote_account.uri,
      'content' => 'Land Cruiser #cars',
      'souqListing' => payload,
    }
  end

  before do
    write_taxonomy_version(9)
    Souq::TaxonomyCache.reset!
  end

  def stub_note(body = note, status_code: 200)
    stub_request(:get, uri).to_return(status: status_code, body: body.to_json, headers: { 'Content-Type' => 'application/activity+json' })
  end

  def perform
    Souq::Federation::FetchRemoteListingWorker.new.perform(status.id)
  end

  describe Souq::Peer do
    it 'normalizes its domain and codes' do
      expect(peer).to have_attributes(domain: 'kw.example', country_code: 'KW', currency: 'KWD', active: true)
    end

    it 'refuses an unsupported currency or a bad domain' do
      expect(described_class.new(domain: 'not a domain', country_code: 'KW', currency: 'KWD')).to_not be_valid
      expect(described_class.new(domain: 'sa.example', country_code: 'SA', currency: 'EUR')).to_not be_valid
    end

    it 'answers only for active peers' do
      expect(described_class.peer_domain?('KW.example')).to be true
      peer.update!(active: false)

      expect(described_class.peer_domain?('kw.example')).to be false
      expect(described_class.for_domain('kw.example')).to be_nil
    end
  end

  describe 'enqueueing' do
    it 'reads back a new status of an active peer once it is committed' do
      expect(Souq::Federation::FetchRemoteListingWorker).to have_enqueued_sidekiq_job(status.id)
    end

    it 'ignores other servers, local statuses and private statuses' do
      other = Fabricate(:status, account: Fabricate(:account, domain: 'other.example'), local: false, uri: 'https://other.example/1')
      local = Fabricate(:status)
      private_status = Fabricate(:status, account: remote_account, local: false, uri: 'https://kw.example/2', visibility: :private)

      [other, local, private_status].each do |record|
        expect(Souq::Federation::FetchRemoteListingWorker).to_not have_enqueued_sidekiq_job(record.id)
      end
    end

    it 'reads back again after an Update of the status, even an implicit one' do
      status
      Sidekiq::Worker.clear_all
      update = note.merge('type' => 'Note')

      ActivityPub::ProcessStatusUpdateService.new.call(status, { 'type' => 'Update', 'object' => update }, update)

      expect(Souq::Federation::FetchRemoteListingWorker).to have_enqueued_sidekiq_job(status.id)
    end
  end

  describe Souq::Federation::FetchRemoteListingWorker do
    it 'stores the remote listing read from the origin' do
      stub_note
      perform

      listing = status.reload.souq_listing
      expect(listing).to have_attributes(
        local: false, peer: peer, account_id: remote_account.id, category: cars, category_code: 'cars',
        title: 'Land Cruiser 2019', price_mode: 'fixed', price_minor: 4_500_250, currency: 'KWD',
        location_id: nil, remote_location: { 'country' => 'KW', 'code' => 'hawalli', 'name_en' => 'Hawalli', 'name_ar' => 'حولي' },
        attribute_values: { 'year' => 2019, 'brand' => 'toyota' }, state: 'active', remote_payload_version: 4
      )
      expect(listing.published_at).to eq status.created_at
      expect(DistributionWorker).to have_enqueued_sidekiq_job(status.id, { 'update' => true, 'skip_notifications' => true })
    end

    it 'updates the listing when the origin changed it' do
      stub_note
      perform
      payload['price'] = { 'mode' => 'negotiable', 'amount' => '4000', 'currency' => 'KWD', 'period' => 'once' }
      payload['state'] = 'sold'
      stub_note
      perform

      expect(status.reload.souq_listing).to have_attributes(price_mode: 'negotiable', price_minor: 4_000_000, state: 'sold')
      expect(Souq::Listing.where(status_id: status.id).count).to eq 1
    end

    it 'removes the listing when the Note no longer carries one' do
      stub_note
      perform
      stub_note(note.except('souqListing'))
      perform

      expect(Souq::Listing.where(status_id: status.id)).to be_empty
    end

    it 'hides the listing when the origin no longer serves the status' do
      stub_note
      perform
      stub_request(:get, uri).to_return(status: 404)
      perform

      expect(status.reload.souq_listing).to be_state_hidden
    end

    it 'stores nothing for a malformed listing' do
      payload['price'] = { 'mode' => 'fixed', 'amount' => '-3', 'currency' => 'KWD' }
      stub_note
      perform

      expect(Souq::Listing.where(status_id: status.id)).to be_empty
    end

    it 'refuses a Note whose id does not match the status' do
      stub_note(note.merge('id' => 'https://kw.example/users/seller/statuses/2'))
      perform

      expect(Souq::Listing.where(status_id: status.id)).to be_empty
    end

    it 'keeps an unknown category as a social post, without a card' do
      payload['category'] = 'camels'
      stub_note
      perform

      expect(status.reload.souq_listing).to have_attributes(category_id: nil, category_code: 'camels')
      json = serialized_record_json(status, REST::StatusSerializer, options: { scope: nil, scope_name: :current_user })
      expect(json).to_not have_key('souq_listing')
    end

    it 'shows a known category as a card with the location of its country' do
      stub_note
      perform

      json = serialized_record_json(status.reload, REST::StatusSerializer, options: { scope: nil, scope_name: :current_user })
      expect(json['souq_listing']).to include(
        'title' => 'Land Cruiser 2019',
        'category' => include('code' => 'cars', 'name_en' => 'Cars'),
        'price' => { 'mode' => 'fixed', 'amount' => '4500.250', 'minor' => 4_500_250, 'currency' => 'KWD', 'period' => 'once' },
        'location' => { 'code' => 'hawalli', 'name_en' => 'Hawalli', 'name_ar' => 'حولي', 'country' => 'KW' }
      )
    end

    it 'does not fetch anything for a server that is not a peer' do
      peer.update!(active: false)
      perform

      expect(a_request(:get, uri)).to_not have_been_made
    end
  end

  describe 'round trip' do
    it 'reads what a SUQ server sends' do
      doha = Fabricate(:souq_location, code: 'doha', name_en: 'Doha', name_ar: 'الدوحة', kind: 'region')
      local_status = Fabricate(:status, visibility: :public)
      Fabricate(:souq_listing, status: local_status, category: cars, category_code: 'cars', title: 'Patrol', price_mode: 'fixed',
                               price_minor: 9_900_000, currency: 'QAR', price_period: 'once', location: doha, attribute_values: { 'year' => 2021 })
      sent = serialized_record_json(local_status.reload, ActivityPub::NoteSerializer, adapter: ActivityPub::Adapter)

      read = described_class.call(sent['souqListing'], peer: peer)

      expect(read).to include(
        category_code: 'cars', category_id: cars.id, title: 'Patrol', price_mode: 'fixed', price_minor: 9_900_000, currency: 'QAR',
        remote_location: { 'country' => 'QA', 'code' => 'doha', 'name_en' => 'Doha', 'name_ar' => 'الدوحة' },
        attribute_values: { 'year' => 2021 }, state: 'active', remote_payload_version: 9
      )
    end
  end
end
