# frozen_string_literal: true

module Souq
  module Search
    # Listing search (design section 6.3): `GET /api/v1/souq/listings` and the
    # listings of one seller, `GET /api/v1/souq/accounts/:id/listings`.
    #
    # Returns one page of status ids, in order, and the signed cursor of the
    # next page. Pagination is keyset only, never OFFSET:
    # - `newest`: key `(published_at, status_id)`, `max_id` still accepted;
    # - `price_asc` / `price_desc`: key `(price_minor, status_id)`, listings
    #   without an amount are left out.
    #
    # Visibility follows Mastodon's public timeline (PublicFeed): kept public
    # statuses of accounts that are neither suspended nor silenced, minus what
    # the signed-in viewer blocked, muted or domain-blocked, through the same
    # Account helpers. A hidden (moderated) listing and a listing past its
    # date are never in any state the search accepts. The listings of one
    # seller also include `unlisted` statuses, like the account statuses API;
    # the controller answers an empty list when that account blocks the
    # viewer. Only the seller reads their own `expired` and `hidden` listings
    # there (`state[]=expired`, `state[]=hidden`).
    class Listings
      SORTS = %w(newest price_asc price_desc).freeze
      SCOPES = %w(local gulf).freeze
      STATES = %w(active reserved sold).freeze
      # What a seller also reads in their own listings, and nobody else.
      OWNER_STATES = %w(expired hidden).freeze
      DEFAULT_LIMIT = 20
      MAX_LIMIT = 40
      ZERO = /\A0+(\.0+)?\z/

      # Keyset of each sort: the ORDER BY, the "after this key" condition and
      # the key column. Constant SQL only; the key values are bound.
      KEYSETS = {
        'newest' => {
          order: 'souq_listings.published_at DESC, souq_listings.status_id DESC',
          after: '(souq_listings.published_at, souq_listings.status_id) < (?, ?)',
          key: 'souq_listings.published_at',
        },
        'price_asc' => {
          order: 'souq_listings.price_minor ASC, souq_listings.status_id ASC',
          after: '(souq_listings.price_minor, souq_listings.status_id) > (?, ?)',
          key: 'souq_listings.price_minor',
        },
        'price_desc' => {
          order: 'souq_listings.price_minor DESC, souq_listings.status_id DESC',
          after: '(souq_listings.price_minor, souq_listings.status_id) < (?, ?)',
          key: 'souq_listings.price_minor',
        },
      }.freeze

      Page = Struct.new(:status_ids, :next_cursor, keyword_init: true)

      def self.call(...)
        new(...).call
      end

      # `params` is a plain hash with string keys (the query parameters).
      def initialize(params, viewer: nil, account: nil)
        @params = params
        @viewer = viewer
        @account = account
        @errors = {}
      end

      def call
        rows = scope.pluck(:status_id, KEYSETS.fetch(@sort)[:key])
        Page.new(status_ids: rows.map(&:first), next_cursor: next_cursor(rows))
      end

      # The relation of one page, ordered and limited. Public for the
      # benchmark, which explains it (Souq::Bench).
      def scope
        @snapshot = Souq::TaxonomyCache.snapshot
        conditions = parse
        raise InvalidQuery, @errors if @errors.any?

        relation(conditions).limit(@limit)
      end

      private

      # --- parameters -------------------------------------------------------

      def parse
        @sort = parse_sort
        @limit = parse_limit
        @position = parse_position
        @origin = parse_origin
        {
          category_ids: parse_categories,
          location_ids: parse_location,
          states: parse_states,
          price_modes: parse_price_modes,
          price: parse_price,
          attributes: parse_attributes,
        }
      end

      def parse_sort
        sort = @params.fetch('sort', 'newest')
        return sort if SORTS.include?(sort)

        error(:sort, "must be one of #{SORTS.join(', ')}")
        'newest'
      end

      def parse_limit
        raw = @params['limit']
        return DEFAULT_LIMIT if raw.blank?
        return error(:limit, 'must be a positive integer') && DEFAULT_LIMIT unless raw.is_a?(String) && /\A\d+\z/.match?(raw) && raw.to_i.positive?

        [raw.to_i, MAX_LIMIT].min
      end

      def parse_position
        cursor = @params['cursor']
        max_id = @params['max_id']
        return error(:cursor, 'cannot be combined with max_id') && nil if cursor.present? && max_id.present?
        return decode_cursor(cursor) if cursor.present?
        return max_id_position(max_id) if max_id.present?

        nil
      end

      def decode_cursor(token)
        value, status_id = Cursor.decode(token, @sort)
        return [parse_time(value), status_id] if @sort == 'newest'
        return [value, status_id] if value.is_a?(Integer)

        error(:cursor, 'is invalid') && nil
      rescue InvalidQuery => e
        @errors.merge!(e.details)
        nil
      end

      def parse_time(value)
        Time.iso8601(value.to_s)
      rescue ArgumentError
        error(:cursor, 'is invalid') && nil
      end

      # Mastodon ids are Snowflakes ordered in time, so `max_id` keeps working
      # for Elk: the key is the listing of that status, or the moment encoded
      # in the id when that status carries no listing.
      def max_id_position(max_id)
        return error(:max_id, 'is only accepted with sort=newest') && nil unless @sort == 'newest'
        return error(:max_id, 'must be a status id') && nil unless max_id.is_a?(String) && /\A\d+\z/.match?(max_id)

        id = max_id.to_i
        published_at = Souq::Listing.where(status_id: id).pick(:published_at) || Time.at(Rational(id >> 16, 1000)).utc
        [published_at, id]
      end

      # `scope=local` (default): this server's listings only. `scope=gulf` adds
      # the listings read from active peers (F2, design section 10.3), with a
      # known category only; `country=KW` narrows it to one country. The
      # listings of one seller are never narrowed: they belong to one server.
      def parse_origin
        scope = @params.fetch('scope', 'local')
        country = @params['country']
        return error(:scope, "must be one of #{SCOPES.join(', ')}") && { scope: 'local' } unless SCOPES.include?(scope)
        return { scope: scope } if country.blank?
        return error(:country, 'requires scope=gulf') && { scope: scope } unless scope == 'gulf'
        return error(:country, 'must be an ISO 3166-1 alpha-2 code') && { scope: scope } unless country.is_a?(String) && /\A[A-Z]{2}\z/.match?(country)

        { scope: scope, country: country }
      end

      def parse_categories
        ids = category_ids
        market = market_category_ids
        return market if ids.nil?
        return ids if market.nil?

        ids & market
      end

      def category_ids
        code = @params['category']
        return if code.blank?

        entry = active_category(code)
        return error(:category, 'is unknown') && [] if entry.nil?

        subtree(entry, descendants: @params['descendants'] != 'false')
      end

      def market_category_ids
        code = @params['market']
        return if code.blank?

        market = Souq::Market.find_by(code: code.to_s, active: true)
        return error(:market, 'is unknown') && [] if market.nil?

        market.market_categories.pluck(:category_id).flat_map do |id|
          entry = @snapshot.category_by_id(id)
          entry && entry[:active] ? subtree(entry, descendants: true) : []
        end.uniq
      end

      def active_category(code)
        entry = @snapshot.category(code.to_s)
        entry if entry && entry[:active]
      end

      # Ids come from the in-memory tree (design section 8.3): a category move
      # never touches listings, the subtree is computed at read time.
      def subtree(entry, descendants:)
        ids = [entry[:id]]
        ids += @snapshot.descendants(entry[:code]).select { |child| child[:active] }.pluck(:id) if descendants
        ids
      end

      def parse_location
        code = @params['location']
        return if code.blank?

        location = Souq::Location.find_by(code: code.to_s, active: true)
        return error(:location, 'is unknown') && [] if location.nil?

        Souq::Location.where(active: true)
          .where('souq_locations.id = :id OR souq_locations.ancestor_ids @> ARRAY[:id]::bigint[]', id: location.id)
          .pluck(:id)
      end

      def parse_states
        states = Array(@params.fetch('state', 'active'))
        states += ['reserved'] if @params['include_reserved'] == 'true'
        allowed = owner? ? STATES + OWNER_STATES : STATES
        unknown = states - allowed
        error(:state, "must be one of #{allowed.join(', ')}") if unknown.any? || states.empty? || !states.all?(String)
        states.uniq
      end

      def parse_price_modes
        modes = @params['price_mode']
        return if modes.nil?

        modes = Array(modes)
        allowed = Souq::Listing.price_modes.keys
        error(:price_mode, "must be among #{allowed.join(', ')}") if modes.empty? || !modes.all? { |mode| allowed.include?(mode) }
        modes
      end

      # Amounts are decimal strings in major units, like the listing API, and
      # are converted with the exponent of the currency (QAR x100, KWD x1000).
      # A price filter or a price sort always applies one currency: comparing
      # amounts of two currencies would be meaningless.
      def parse_price
        currency = @params.fetch('currency', Souq.configuration.default_currency)
        accepted = @origin[:scope] == 'gulf' ? Configuration::EXPONENTS.keys : Souq.configuration.allowed_currencies
        return error(:currency, 'is not accepted on this server') && nil unless accepted.include?(currency)

        min = price_bound(:price_min, currency)
        max = price_bound(:price_max, currency)
        error(:price_max, 'must not be lower than price_min') if min && max && max < min
        return unless min || max || @sort != 'newest'

        { currency: currency, min: min, max: max }
      end

      def price_bound(name, currency)
        raw = @params[name.to_s]
        return if raw.blank?
        return error(name, 'must be a decimal amount') && nil unless raw.is_a?(String)
        return 0 if ZERO.match?(raw)

        Souq::Money.to_minor(raw, currency: currency)
      rescue ArgumentError
        error(name, 'must be a positive decimal amount with the precision of the currency') && nil
      end

      def parse_attributes
        filters = @params['attr']
        return [] if filters.blank?
        return error(:attr, 'must be a set of attribute filters') && [] unless filters.is_a?(Hash)
        return error(:attr, 'requires a category') && [] if @params['category'].blank?

        entry = active_category(@params['category'])
        return [] if entry.nil? # already reported on `category`

        schema = @snapshot.schema(entry[:code])
        return error(:attr, 'cannot be used while the category schema is unavailable') && [] if schema.nil? || schema.invalid?

        filter = AttributeFilter.new(schema, filters).call
        filter.errors.each { |code, messages| messages.each { |message| error(:"attr[#{code}]", message) } }
        filter.conditions
      end

      # --- query ------------------------------------------------------------

      def relation(conditions)
        scope = state_scope(conditions[:states])
        scope = scope.where(souq_listings: { category_id: conditions[:category_ids] }) if conditions[:category_ids]
        scope = scope.where(souq_listings: { location_id: conditions[:location_ids] }) if conditions[:location_ids]
        scope = scope.where(souq_listings: { price_mode: conditions[:price_modes] }) if conditions[:price_modes]
        scope = price_scope(scope, conditions[:price]) if conditions[:price]
        scope = conditions[:attributes].reduce(scope) { |result, condition| result.where(condition) }
        ordered(scope)
      end

      def base_scope
        scope = Souq::Listing
          .joins(:status, :account)
          .where(statuses: { deleted_at: nil, visibility: visibilities })
        @account ? scope.where(souq_listings: { account_id: @account.id }) : origin_filter(public_filters(scope))
      end

      def origin_filter(scope)
        return scope.where(souq_listings: { local: true }) if @origin[:scope] == 'local'

        scope = scope.where.not(souq_listings: { category_id: nil })
        country = @origin[:country]
        peers = Souq::Peer.active
        return scope.where(souq_listings: { local: true }).or(scope.where(souq_listings: { peer_id: peers.select(:id) })) if country.nil?

        from_peers = scope.where(souq_listings: { peer_id: peers.where(country_code: country).select(:id) })
        country == Souq.configuration.country_code ? scope.where(souq_listings: { local: true }).or(from_peers) : from_peers
      end

      # Everybody else never reads a listing past its date, whatever its
      # state. The seller reads all of their own listings by the state shown
      # on the card: one that ran out is `expired`, a sold one stays `sold`.
      def state_scope(states)
        return base_scope.with_effective_state(states) if owner?

        base_scope
          .where(souq_listings: { state: states })
          .where('souq_listings.expires_at IS NULL OR souq_listings.expires_at > ?', Time.current)
      end

      def owner?
        @account.present? && @viewer.present? && @viewer.id == @account.id
      end

      def visibilities
        names = @account ? %w(public unlisted) : %w(public)
        names.map { |name| ::Status.visibilities.fetch(name) }
      end

      def public_filters(scope)
        scope = scope.merge(::Account.without_suspended.without_silenced)
        return scope if @viewer.nil?

        scope = scope.where.not(souq_listings: { account_id: @viewer.excluded_from_timeline_account_ids })
        scope = scope.merge(::Account.not_domain_blocked_by_account(@viewer)) if @viewer.excluded_from_timeline_domains.present?
        scope
      end

      def price_scope(scope, price)
        scope = scope.where(souq_listings: { currency: price[:currency] }).where.not(souq_listings: { price_minor: nil })
        scope = scope.where(souq_listings: { price_minor: price[:min].. }) if price[:min]&.positive?
        scope = scope.where(souq_listings: { price_minor: ..price[:max] }) if price[:max]
        scope
      end

      def ordered(scope)
        keyset = KEYSETS.fetch(@sort)
        scope = scope.reorder(Arel.sql(keyset[:order]))
        @position.nil? ? scope : scope.where(keyset[:after], *@position)
      end

      def next_cursor(rows)
        return unless rows.size == @limit

        status_id, value = rows.last
        value = value.utc.iso8601(6) if @sort == 'newest'
        Cursor.encode(@sort, [value, status_id])
      end

      def error(field, message)
        (@errors[field.to_s] ||= []) << message
        true
      end
    end
  end
end
