# frozen_string_literal: true

module Souq
  # Single, reload-safe entry point that extends Mastodon's Status and the
  # ordinary read surfaces for SOUQ.
  #
  # It is called from config/initializers/souq.rb inside a `to_prepare` block
  # and stays idempotent so that code reloading in development (which re-runs
  # `to_prepare`) never adds the same attribute or prepend twice.
  module StatusExtension
    # Each account pins up to 6 statuses, shown next to its stories
    # (ben, 2026-12-12). Mastodon allows 5.
    PIN_LIMIT = 6

    # Status ids whose SOUQ listing sits in the moderation state `hidden`
    # (design section 3.6 and 5.3). Those statuses must leave every *public*
    # read surface, the same way a status the reader may not see does: the
    # client only hides the card, so without this the post text and its media
    # stay readable through the status and timeline endpoints (audit M-05.4).
    #
    # The owner keeps access (see StatusPolicyMethods#show?), following
    # Mastodon's own convention that an author always resolves their own
    # status; the platform locks the *state transition*, not the read.
    HIDDEN_LISTING_STATUS_IDS = -> { Souq::Listing.state_hidden.select(:status_id) }

    # Removes a hidden listing from a status relation, shares included. A share
    # (reblog) keeps its own id and its own author and carries the hidden status
    # in its nested payload, so an id-based filter misses it and the shared
    # content stays readable (audit M-05.4). `reblog_of_id` is NULL on ordinary
    # statuses and SQL's `NOT IN` never matches NULL, so the NULL branch is
    # spelled out explicitly.
    #
    # `keep_author` narrows the filter to the hidden listings of *other*
    # accounts, which is how a profile owner keeps seeing their own hidden
    # listing while a share of someone else's hidden listing still leaves their
    # profile.
    def self.without_hidden_listings(relation, keep_author: nil)
      hidden = HIDDEN_LISTING_STATUS_IDS.call
      hidden = hidden.where.not(account_id: keep_author.id) if keep_author

      base = relation.where.not(id: hidden)
      base.where(reblog_of_id: nil).or(base.where.not(reblog_of_id: hidden))
    end

    module StatusPolicyMethods
      # `record` is a Status. A hidden listing is not readable by anyone except
      # its author, so `GET /api/v1/statuses/:id` and the SOUQ read API
      # (`GET /api/v1/souq/listings/:id`, which authorizes the same policy)
      # answer the same 404 as an unknown id. The check looks at `proper`, the
      # status a share points to, so a share created before the masking (with a
      # different id and a different author) is answered the same way.
      def show?
        proper = record.proper
        return false if proper.souq_listing&.state_hidden? && proper.account_id != current_account&.id

        super
      end
    end

    module PublicFeedMethods
      def public_scope
        Souq::StatusExtension.without_hidden_listings(super)
      end
    end

    module AccountStatusesFilterMethods
      # A hidden listing leaves its author's profile too, but the author keeps
      # seeing it on their own profile; its shares leave the booster's profile.
      #
      # The exception is narrowed to the owner of the original content: the
      # profile owner reads their own hidden listing, but a share of *another*
      # account's hidden listing still leaves their profile. A blanket
      # `return super if current_account == account` would have opened the whole
      # profile, booster shares of someone else's hidden listing included
      # (audit M-05.4).
      def initial_scope
        return Souq::StatusExtension.without_hidden_listings(super, keep_author: current_account) if current_account == account

        Souq::StatusExtension.without_hidden_listings(super)
      end
    end

    module FeedMethods
      def from_redis(limit, max_id, since_id, min_id)
        Souq::StatusExtension.without_hidden_listings(super)
      end
    end

    # A distribution task can be enqueued while the listing is still visible and
    # run only after the masking (audit M-05.4): running it must publish nothing
    # to the public streams and insert nothing into a reader feed. Looking at
    # `proper` also drops a share of a hidden listing.
    module FanOutOnWriteMethods
      def call(status, options = {})
        return if status.proper.souq_listing&.state_hidden?

        super
      end
    end

    # Same guard for a feed insertion task enqueued before the masking: the
    # worker re-reads the status, so it refuses a listing hidden by the time it
    # runs, whatever the reader it was destined for.
    module FeedInsertWorkerMethods
      def perform(status_id, id, type = 'home', options = {})
        status = Status.find_by(id: status_id)
        return if status&.proper&.souq_listing&.state_hidden?

        super
      end
    end

    # F1 (design section 10.1): the `souqListing` term is declared in the
    # context of an activity only when one of its Notes carries a listing.
    # Mastodon reads context extensions from a frozen map, so the SUQ entry is
    # resolved here and every other key goes through unchanged.
    module ActivityPubAdapterMethods
      def serialized_context(named_contexts_map, context_extensions_map)
        return super unless context_extensions_map.key?(:souq_listing)

        context = super(named_contexts_map, context_extensions_map.except(:souq_listing))
        context = [context] unless context.is_a?(Array)
        if context.last.is_a?(Hash)
          context[-1] = context.last.merge(Souq::Federation.context_extension)
        else
          context << Souq::Federation.context_extension
        end
        context
      end
    end

    module NoteSerializerMethods
      def serializable_hash(adapter_options = nil, options = {}, adapter_instance = self.class.serialization_adapter_instance)
        extensions = adapter_options&.fetch(:context_extensions, nil)
        extensions[:souq_listing] = true if extensions && Souq::Federation.outbound_listing(object)
        super
      end
    end

    # F2: an `Update` of a peer's status may change only its listing (price,
    # state), which Mastodon sees as an implicit update without saving the
    # status. The listing is read back from the origin after every update.
    module ProcessStatusUpdateServiceMethods
      def call(status, activity_json, object_json, request_id: nil)
        result = super
        Souq::Federation.enqueue_fetch(status)
        result
      end
    end

    # A remote listing whose category code is unknown here stays a social post:
    # no card (design section 10.2).
    def self.rest_listing?(status)
      listing = status.souq_listing
      listing.present? && (listing.local? || listing.category_id.present?)
    end

    def self.apply!
      return if @applied

      ::Status.has_one :souq_listing, class_name: 'Souq::Listing', inverse_of: :status
      ::Status.has_one :souq_story, class_name: 'Souq::Story', inverse_of: :status

      # Mirror the declaration in app/models/status.rb and add the SOUQ
      # association, so timelines preload it instead of querying once per
      # status.
      ::Status.cache_associated(
        *::Status::CACHEABLE_ASSOCIATIONS, :souq_listing, :souq_story,
        reblog: [*::Status::CACHEABLE_ASSOCIATIONS, :souq_listing, :souq_story],
        thread: :account
      )

      # Resolve the parent serializer first: the reverse order triggers a
      # circular dependency (StatusSerializer -> QuoteSerializer ->
      # ShallowStatusSerializer) and raises a NameError with lazy loading.
      #
      # ActiveModelSerializers copies a subclass' attributes at definition
      # time, so the attribute must be added to both classes explicitly.
      [::REST::StatusSerializer, ::REST::ShallowStatusSerializer].each do |serializer|
        serializer.attribute :souq_listing, if: -> { Souq::StatusExtension.rest_listing?(object) } do
          Souq::REST::ListingSerializer.new(object.souq_listing).as_json
        end

        # The client opens a story in the Stories screen; `expires_at` is when
        # it leaves the Stories feed (it stays on the profile).
        serializer.attribute :souq_story, if: -> { object.souq_story.present? } do
          { expires_at: object.souq_story.expires_at.iso8601 }
        end
      end

      # F1: the Note of a status with a local listing carries it. The adapter
      # turns the key into `souqListing`.
      ::ActivityPub::NoteSerializer.attribute :souq_listing, if: -> { Souq::Federation.outbound_listing(object).present? } do
        Souq::Federation::ListingPayload.call(Souq::Federation.outbound_listing(object))
      end
      ::ActivityPub::NoteSerializer.prepend(NoteSerializerMethods) unless ::ActivityPub::NoteSerializer <= NoteSerializerMethods
      ::ActivityPub::Adapter.prepend(ActivityPubAdapterMethods) unless ::ActivityPub::Adapter <= ActivityPubAdapterMethods

      # F2: a status from an active peer is read back from its origin once it
      # is committed, and after each of its updates.
      ::Status.define_method(:souq_fetch_remote_listing) do
        Souq::Federation.enqueue_fetch(self)
      end

      ::Status.after_create_commit :souq_fetch_remote_listing, unless: :local? unless ::Status._commit_callbacks.any? { |callback| callback.filter == :souq_fetch_remote_listing }
      ::ActivityPub::ProcessStatusUpdateService.prepend(ProcessStatusUpdateServiceMethods) unless ::ActivityPub::ProcessStatusUpdateService <= ProcessStatusUpdateServiceMethods

      # Attach the listing inside the transaction PostStatusService opens
      # around `@status.save!`: if the listing is rejected, the status rolls
      # back with it and no distribution job is enqueued. The draft guard keeps
      # ordinary statuses and the standard Mastodon API untouched.
      #
      # Declared only once: in development `to_prepare` re-runs after each code
      # reload, which resets @applied, and a second declaration would attach the
      # listing twice.
      ::Status.define_method(:souq_attach_listing) do
        Souq::Listings::Create.attach!(self, Souq::Current.listing_draft)
      end

      ::Status.after_create :souq_attach_listing, if: -> { local? && Souq::Current.listing_draft.present? } unless ::Status._create_callbacks.any? { |callback| callback.filter == :souq_attach_listing }

      # Same for a story: Souq::Stories::Create sets the draft, the row joins
      # the status transaction.
      ::Status.define_method(:souq_attach_story) do
        Souq::Stories::Create.attach!(self)
      end

      ::Status.after_create :souq_attach_story, if: -> { local? && Souq::Current.story_draft.present? } unless ::Status._create_callbacks.any? { |callback| callback.filter == :souq_attach_story }

      # Apply the SOUQ listing edit inside the transaction UpdateStatusService
      # opens around `@status.save!`, exactly like the creation callback above.
      # The `after_update` hook fires while the status row is still uncommitted,
      # so a failure in any later step of the service cancels the status and the
      # listing together, and the distribution jobs enqueued after the commit
      # already carry the new content.
      #
      # The draft holds normalized values and ids only (never an ActiveRecord
      # object), and its `consumed` flag makes sure the listing is written once
      # even if the status is saved again later in the same call (e.g. by
      # ProcessHashtagsService).
      ::Status.define_method(:souq_apply_listing_update) do
        Souq::Listings::Update.apply!(self, Souq::Current.listing_update)
      end

      ::Status.after_update :souq_apply_listing_update, if: -> { Souq::Current.listing_update.present? && !Souq::Current.listing_update[:consumed] && Souq::Current.listing_update[:status_id] == id } unless ::Status._update_callbacks.any? { |callback| callback.filter == :souq_apply_listing_update }

      # Remove hidden listings from every local read surface the reader can hit
      # directly. `StatusPolicy` covers the status and SOUQ read APIs, the other
      # three cover the timelines (public, profile, redis-backed home). The last
      # two close the deferred path: a distribution or feed insertion task
      # enqueued while the listing was visible and run after the masking.
      ::StatusPolicy.prepend(StatusPolicyMethods) unless ::StatusPolicy <= StatusPolicyMethods
      ::PublicFeed.prepend(PublicFeedMethods) unless ::PublicFeed <= PublicFeedMethods
      ::AccountStatusesFilter.prepend(AccountStatusesFilterMethods) unless ::AccountStatusesFilter <= AccountStatusesFilterMethods
      ::Feed.prepend(FeedMethods) unless ::Feed <= FeedMethods
      ::FanOutOnWriteService.prepend(FanOutOnWriteMethods) unless ::FanOutOnWriteService <= FanOutOnWriteMethods
      ::FeedInsertWorker.prepend(FeedInsertWorkerMethods) unless ::FeedInsertWorker <= FeedInsertWorkerMethods

      # StatusPinValidator and the instance serializer (`max_pinned_statuses`)
      # read the constant at call time. The validator is reloaded in
      # development, hence the comparison instead of a flag.
      unless ::StatusPinValidator::PIN_LIMIT == PIN_LIMIT
        ::StatusPinValidator.send(:remove_const, :PIN_LIMIT)
        ::StatusPinValidator.const_set(:PIN_LIMIT, PIN_LIMIT)
      end

      @applied = true
    end
  end
end
