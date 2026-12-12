# frozen_string_literal: true

require_relative '../souq/demo_listings'
require_relative '../souq/demo_stories'

namespace :souq do
  namespace :demo do
    desc 'Create the SUQ demo listings. Usage: rake souq:demo:create OWNER=<username> [DRY_RUN=1]'
    task create: :environment do
      reference = ENV['OWNER'].to_s
      owner = reference.empty? ? nil : Account.find_local(reference)
      abort "[souq:demo:create] no local account matches OWNER=#{reference}" if !reference.empty? && owner.nil?

      dry_run = ENV['DRY_RUN'] == '1'
      result = Souq::DemoListings.create!(owner: owner, dry_run: dry_run, log: ->(line) { puts "[souq:demo:create] #{line}" })
      puts "[souq:demo:create] #{dry_run ? 'would create' : 'created'} #{result.created}, skipped #{result.skipped}"
    rescue ArgumentError => e
      abort "[souq:demo:create] #{e.message}"
    ensure
      Souq::Current.taxonomy_snapshot = nil
    end

    desc 'Post the SUQ demo stories and pin demo listings next to them. Usage: rake souq:demo:stories [DRY_RUN=1]'
    task stories: :environment do
      dry_run = ENV['DRY_RUN'] == '1'
      result = Souq::DemoStories.create!(dry_run: dry_run, log: ->(line) { puts "[souq:demo:stories] #{line}" })
      puts "[souq:demo:stories] #{dry_run ? 'would create' : 'created'} #{result.created}, skipped #{result.skipped}, pinned #{result.pinned}"
    rescue ArgumentError => e
      abort "[souq:demo:stories] #{e.message}"
    end

    desc 'Delete every SUQ demo seller and demo listing. Usage: rake souq:demo:purge [DRY_RUN=1]'
    task purge: :environment do
      dry_run = ENV['DRY_RUN'] == '1'
      Souq::DemoListings.purge!(dry_run: dry_run, log: ->(line) { puts "[souq:demo:purge] #{line}" })
      puts "[souq:demo:purge] #{dry_run ? 'dry run, nothing deleted' : 'done'}"
    end
  end
end
