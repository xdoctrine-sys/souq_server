# frozen_string_literal: true

module Souq
  module Listings
    # The status text of a listing: the category hashtag it carries and the
    # length check, shared by Create and Update.
    #
    # Hashtag policy T3-02, option B (decided by ben on 2026-12-08): a listing
    # carries the hashtag of its own category or, failing that, of its closest
    # ancestor that has one. Most listable categories are leaves without a
    # hashtag (a car brand, a property type), so they inherit the hashtag of
    # their parent (`#cars`, `#villas`...).
    module StatusText
      module_function

      # The hashtag a listing in this category carries, or nil when neither the
      # category nor any of its ancestors defines one.
      def hashtag_for(category)
        return category.hashtag if category.hashtag.present?
        return if category.ancestor_ids.blank?

        Souq::Category.where(id: category.ancestor_ids)
          .where.not(hashtag: [nil, ''])
          .order(depth: :desc)
          .pick(:hashtag)
      end

      # Adds the hashtag once, case-insensitively, so the status is
      # discoverable on any server. ProcessHashtagsService rebuilds tags from the
      # text, so an invisible tag would be dropped (design section 5.2, point 3).
      def with_hashtag(text, category)
        hashtag = hashtag_for(category)
        return text if hashtag.blank? || hashtag_in?(text, hashtag)

        text.rstrip.empty? ? "##{hashtag}" : "#{text.rstrip} ##{hashtag}"
      end

      def hashtag_in?(text, hashtag)
        Extractor.extract_hashtags_with_indices(text).any? { |entity| entity[:hashtag].casecmp?(hashtag) }
      end

      # Checks the limit with the server's own validator so URLs and mentions get
      # the same concessions as a normal post.
      def ensure_fits!(account, text, spoiler_text)
        probe = account.statuses.new(text: text, spoiler_text: spoiler_text.to_s)
        StatusLengthValidator.new({}).validate(probe)
        return if probe.errors[:text].empty?

        raise ValidationError, { 'status.status' => ["is too long (maximum is #{StatusLengthValidator::MAX_CHARS} characters)"] }
      end
    end
  end
end
