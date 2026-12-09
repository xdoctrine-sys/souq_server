# frozen_string_literal: true

module Souq
  # The Discussions feed of a category or a market (T16, design section 7.4):
  # public statuses carrying the hashtag of any category of the subtree, and
  # no SOUQ listing (those are in the Annonces tab, T12).
  #
  # It is Mastodon's TagFeed, the class of `/api/v1/timelines/tag`, reused
  # through a subclass so the upstream file stays untouched. TagFeed keeps
  # applying everything a hashtag timeline applies: visibility, suspended and
  # silenced accounts, the viewer's blocks, mutes and domain blocks, the
  # local/remote split and the topic feed access settings. Two hooks change:
  # - `tags_for`: TagFeed keeps only the first 4 tags of `any`, a subtree has
  #   hundreds, so all of them are looked up;
  # - `public_scope`: statuses that carry a listing leave the feed.
  #
  # spec/souq/requests/category_feed_spec.rb pins the TagFeed signature and
  # hooks, so a Mastodon upgrade that changes them fails loudly.
  class CategoryFeed < ::TagFeed
    WITHOUT_LISTING = 'NOT EXISTS (SELECT 1 FROM souq_listings WHERE souq_listings.status_id = statuses.id)'

    # `names` are the hashtags of the subtree, without `#`. Returns nil when
    # none of them was ever used on this server (no Tag row): the feed is
    # empty then.
    def self.build(names, account, options = {})
      names = names.compact_blank.uniq
      tag = ::Tag.matching_name(names).first if names.any?
      new(tag, account, options.merge(any: names)) if tag
    end

    private

    def tags_for(names)
      ::Tag.matching_name(Array(names)).pluck(:id) if names.present?
    end

    def public_scope
      super.where(WITHOUT_LISTING)
    end
  end
end
