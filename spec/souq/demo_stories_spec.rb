# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('engines', 'souq', 'lib', 'souq', 'demo_stories')

# rake souq:demo:stories: real demo videos go through the same rules as
# POST /api/v1/souq/stories, and souq:demo:purge removes them with the rest.
RSpec.describe Souq::DemoStories do
  let(:spec_count) { described_class.data['stories'].size }

  before do
    admin = Fabricate(:user).account
    document = Souq::Taxonomy::Document.load(Souq::Engine.root.join('db', 'taxonomy', 'qa.json').to_s)
    Souq::Taxonomy::Importer.call(document: document, account: admin, dry_run: false)
    Souq::TaxonomyCache.reset!
  end

  after { Souq::Current.taxonomy_snapshot = nil }

  it 'checks the file without writing anything' do
    result = described_class.create!(dry_run: true)

    expect(result.created).to eq(spec_count)
    expect(Souq::Story.count).to eq(0)
    expect(Souq::DemoListings.demo_accounts).to be_empty
  end

  it 'posts every story with a converted vertical video, shows them in Stories, pins listings and is purged', :attachment_processing do
    Souq::DemoListings.create!(owner: nil)
    result = described_class.create!

    expect(result.created).to eq(spec_count)
    expect(Souq::Story.count).to eq(spec_count)
    Souq::Story.includes(status: :media_attachments).find_each do |story|
      media = story.status.media_attachments.sole
      expect(Souq::Story::VIDEO_TYPES).to include(media.type)
      expect(media.file.meta['original']).to include('width' => 540, 'height' => 960)
    end
    expect(Souq::StoryFeed.new(nil).get(40).size).to eq(spec_count)
    expect(StatusPin.where(account: Souq::DemoListings.demo_accounts).group(:account_id).count.values).to all(eq(described_class::PIN_COUNT))

    expect(described_class.create!.created).to eq(0)

    Souq::DemoListings.purge!
    expect(Souq::Story.count).to eq(0)
  end
end
