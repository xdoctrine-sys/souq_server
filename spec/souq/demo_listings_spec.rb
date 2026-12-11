# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('engines', 'souq', 'lib', 'souq', 'demo_listings')

# rake souq:demo:create / souq:demo:purge, run against the real Qatar taxonomy
# so that every demo listing is checked by the same validation as the API.
RSpec.describe Souq::DemoListings do
  let(:owner) { Fabricate(:user).account }
  let(:spec_count) { described_class.data['listings'].size }

  before do
    admin = Fabricate(:user).account
    document = Souq::Taxonomy::Document.load(Souq::Engine.root.join('db', 'taxonomy', 'qa.json').to_s)
    Souq::Taxonomy::Importer.call(document: document, account: admin, dry_run: false)
    Souq::TaxonomyCache.reset!
  end

  after { Souq::Current.taxonomy_snapshot = nil }

  it 'validates every listing of the file without writing anything' do
    result = described_class.create!(owner: owner, dry_run: true)

    expect(result.created).to eq(spec_count)
    expect(Souq::Listing.count).to eq(0)
    expect(Account.where(username: 'demo_doha_motors')).to be_empty
  end

  it 'creates the sellers and listings, with the states shown on the owner account' do
    result = described_class.create!(owner: owner)

    expect(result.created).to eq(spec_count)
    expect(described_class.demo_accounts.count).to eq(3)
    expect(Souq::Listing.count).to eq(spec_count)
    expect(MediaAttachment.where.not(status_id: nil).count).to be >= spec_count
    expect(Souq::Listing.where(account: owner).map(&:effective_state)).to contain_exactly('active', 'reserved', 'sold', 'expired')
    expect(Souq::Listing.where.not(price_period: :once).pluck(:price_period)).to include('month')
  end

  it 'creates the sellers when the e-mail domain check is on, as in production' do
    seller_owner = owner
    allow(User).to receive(:skip_mx_check?).and_return(false)
    resolver = instance_double(Resolv::DNS, getresources: [])
    allow(resolver).to receive(:timeouts=)
    allow(Resolv::DNS).to receive(:open).and_yield(resolver)

    expect(described_class.create!(owner: seller_owner).created).to eq(spec_count)
    expect(described_class.demo_accounts.count).to eq(3)
  end

  it 'skips the listings already created when run again' do
    described_class.create!(owner: owner)

    expect(described_class.create!(owner: owner).created).to eq(0)
    expect(Souq::Listing.count).to eq(spec_count)
  end

  it 'purges the demo data and nothing else' do
    unrelated = Fabricate(:status, account: owner, text: 'mine')
    described_class.create!(owner: owner)

    described_class.purge!

    expect(Souq::Listing.count).to eq(0)
    expect(described_class.demo_accounts.count).to eq(0)
    expect(described_class.application).to be_nil
    expect(unrelated.reload).to be_present
    expect(Souq::Listing.where(account: owner).count).to eq(0)
    expect(owner.reload.statuses.count).to eq(1)
  end

  it 'refuses to take over an existing account that is not a demo account' do
    Fabricate(:account, username: 'demo_doha_motors')

    expect { described_class.create!(owner: owner) }.to raise_error(ArgumentError, /not a demo account/)
  end
end
