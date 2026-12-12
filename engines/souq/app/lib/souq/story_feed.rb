# frozen_string_literal: true

module Souq
  # The Stories feed: local public statuses that carry a story and still hold
  # their video, newest first, published within the last `ttl_hours`.
  #
  # It is Mastodon's PublicFeed reused through a subclass, so suspended and
  # silenced accounts, the viewer's blocks, mutes and domain blocks, and the
  # hidden listings filter (Souq::StatusExtension::PublicFeedMethods) keep
  # applying. Two upstream rules are lifted on purpose (ben, 2026-12-12):
  # Stories stays open when the admin restricts the live feeds, and the
  # viewer's language filter does not apply.
  #
  # The age limit is a range on the status id (a snowflake that starts with
  # the creation time), so the query walks the statuses primary key and the
  # unique `souq_stories.status_id` index, with no index on `statuses`.
  # spec/souq/requests/stories_spec.rb pins the PublicFeed hooks used here.
  class StoryFeed < ::PublicFeed
    WITH_STORY = 'EXISTS (SELECT 1 FROM souq_stories WHERE souq_stories.status_id = statuses.id)'

    # An edit can remove or replace the media: the story stays out of the
    # feed until it holds a video again.
    WITH_VIDEO = <<~SQL.squish.freeze
      EXISTS (SELECT 1 FROM media_attachments WHERE media_attachments.status_id = statuses.id
      AND media_attachments.type IN (#{::MediaAttachment.types.values_at(*Souq::Story::VIDEO_TYPES).join(', ')}))
    SQL

    def initialize(account, ttl_hours: Souq::Story.ttl_hours)
      super(account, local: true)
      @ttl_hours = ttl_hours
    end

    private

    def public_scope
      oldest = Mastodon::Snowflake.id_at(@ttl_hours.hours.ago, with_random: false)
      super.where(WITH_STORY).where(WITH_VIDEO).where(statuses: { id: oldest.. })
    end

    def incompatible_feed_settings?
      false
    end

    def local_only?
      true
    end

    def remote_only?
      false
    end

    def language_scope
      ::Status.all
    end
  end
end
