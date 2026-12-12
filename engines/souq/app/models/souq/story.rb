# frozen_string_literal: true

module Souq
  # A story is an ordinary public status with one vertical video, marked by
  # this row. It stays in the Stories feed for `ttl_hours` (an admin setting,
  # read at query time like the listing expiry) and on its author's profile
  # for good. Likes, replies, bookmarks and shares are the status' own.
  class Story < ApplicationRecord
    DEFAULT_TTL_HOURS = 24
    TTL_RANGE = (1..720)
    MAX_DURATION_SECONDS = 60

    # Mastodon stores a silent video as `gifv`: both are accepted.
    VIDEO_TYPES = %w(video gifv).freeze

    belongs_to :status, class_name: '::Status'
    belongs_to :account, class_name: '::Account'

    validates :status_id, uniqueness: true
    validate :consistent_status

    # The admin setting; 24 hours until the settings row exists. Read once per
    # request or job, since every serialized story needs it.
    def self.ttl_hours
      Souq::Current.story_ttl_hours ||= Souq::Setting.uncached { Souq::Setting.where(id: 1).pick(:story_ttl_hours) } || DEFAULT_TTL_HOURS
    end

    def expires_at(ttl = self.class.ttl_hours)
      status.created_at + ttl.hours
    end

    private

    def consistent_status
      return unless status

      errors.add(:status, 'must be local') unless status.local?
      errors.add(:status, 'must be public') unless status.public_visibility?
      errors.add(:status, 'must not be a reblog') if status.reblog?
      errors.add(:account, 'must own the status') unless account_id == status.account_id
    end
  end
end
