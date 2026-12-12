# frozen_string_literal: true

require 'yaml'
require_relative 'demo_listings'

module Souq
  # Demo stories to try the Stories screen on a real server
  # (rake souq:demo:stories). They are posted by the demo sellers through the
  # demo OAuth application, so `Souq::DemoListings.purge!` removes them too.
  #
  # A story stays in the Stories screen for the admin-set duration (24 hours
  # by default): running the task again posts the stories that left it.
  module DemoStories
    PIN_COUNT = 6

    Result = Struct.new(:created, :skipped, :pinned, keyword_init: true)

    module_function

    def data
      YAML.safe_load_file(DemoListings::ROOT.join('stories.yml'))
    end

    def create!(dry_run: false, log: ->(_line) {})
      sellers_spec = DemoListings.data.fetch('sellers')
      result = Result.new(created: 0, skipped: 0, pinned: 0)
      app = dry_run ? DemoListings.application : DemoListings.find_or_create_application!
      sellers = {}

      data.fetch('stories').each do |spec|
        seller = sellers_spec.fetch(spec['seller']) { raise ArgumentError, "unknown seller #{spec['seller']}" }
        video = DemoListings::ROOT.join('videos', spec['video'])
        raise ArgumentError, "missing video #{spec['video']}" unless video.file?

        account = sellers[spec['seller']] ||= dry_run ? Account.find_local(seller['username']) : DemoListings.find_or_create_seller!(seller)

        if account && app && live_story?(account, spec['text'], app)
          log.call("exists  @#{seller['username']} — #{spec['text'].truncate(50)}")
          result.skipped += 1
          next
        end

        if dry_run
          log.call("valid   @#{seller['username']} — #{spec['text'].truncate(50)}")
        else
          create_story!(account, spec, video, app)
          log.call("created @#{seller['username']} — #{spec['text'].truncate(50)}")
        end
        result.created += 1
      end

      result.pinned = dry_run ? 0 : sellers.values.compact.sum { |account| pin_listings!(account, app) }
      log.call("pinned  #{result.pinned} demo listing(s)") unless dry_run
      result
    end

    # A story with the same text, still in the Stories screen.
    def live_story?(account, text, app)
      oldest = Mastodon::Snowflake.id_at(Souq::Story.ttl_hours.hours.ago, with_random: false)
      Souq::Story.joins(:status).exists?(account_id: account.id, statuses: { application_id: app.id, text: text, id: oldest.. })
    end

    def create_story!(account, spec, video, app)
      media = File.open(video) do |file|
        MediaAttachment.create!(account: account, file: file, description: spec['text'].truncate(140))
      end

      Souq::Stories::Create.call(
        account,
        status: { text: spec['text'], language: spec['language'], media_ids: [media.id.to_s] },
        application: app
      )
    end

    # Pins the seller's newest demo listings, up to PIN_COUNT pins in all.
    def pin_listings!(account, app)
      room = PIN_COUNT - account.status_pins.count
      return 0 unless room.positive?

      candidates = Status.where(account_id: account.id, application_id: app.id)
                         .where(id: Souq::Listing.where(account_id: account.id).select(:status_id))
                         .where.not(id: account.status_pins.select(:status_id))
                         .order(id: :desc).limit(room)
      candidates.each { |status| StatusPin.create!(account: account, status: status) }
      candidates.size
    end
  end
end
