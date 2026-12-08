# frozen_string_literal: true

module Souq
  # Search benchmark (design section 8.2): fills a local database with fake
  # listings, then measures the typical searches with EXPLAIN (ANALYZE,
  # BUFFERS). Never runs in production: the seed writes accounts, statuses and
  # listings directly, without any validation.
  module Bench
    BATCH = 10_000
    ACCOUNTS = 2_000
    DAYS = 180

    # Integer ranges for the attributes of the reference taxonomy; any other
    # integer attribute gets 0..100.
    INTEGER_RANGES = {
      'year' => 1995..2026, 'mileage_km' => 0..400_000, 'engine_cc' => 50..2_000,
      'bedrooms' => 1..8, 'bathrooms' => 1..6, 'experience_years' => 0..30
    }.freeze

    # The typical searches of the report, as query parameters.
    QUERIES = {
      'newest, no filter' => {},
      'newest, root category (vehicles)' => { 'category' => 'vehicles' },
      'newest, category with 190 subcategories (cars)' => { 'category' => 'vehicles__cars' },
      'newest, leaf category (toyota)' => { 'category' => 'vehicles__cars__toyota' },
      'price_asc, cars' => { 'category' => 'vehicles__cars', 'sort' => 'price_asc' },
      'newest, cars, price 20000..60000' => { 'category' => 'vehicles__cars', 'price_min' => '20000', 'price_max' => '60000' },
      'newest, cars, two options' => { 'category' => 'vehicles__cars', 'attr' => { 'transmission' => 'automatic', 'body_type' => %w(suv pickup) } },
      'newest, cars, year >= 2018 and mileage <= 100000' => { 'category' => 'vehicles__cars', 'attr' => { 'year' => { 'gte' => '2018' }, 'mileage_km' => { 'lte' => '100000' } } },
      'newest, real estate in Doha' => { 'category' => 'real_estate', 'location' => 'doha' },
      'price_desc, vehicles market, reserved included' => { 'market' => 'vehicles', 'sort' => 'price_desc', 'include_reserved' => 'true' },
    }.freeze

    module_function

    def guard!(environment)
      raise ArgumentError, 'SOUQ bench is forbidden in production' if environment.to_s == 'production'
    end

    def seed!(count, environment: Rails.env, output: $stdout)
      guard!(environment)
      Souq::Current.reset
      snapshot = Souq::TaxonomyCache.snapshot
      categories = snapshot.roots.flat_map { |root| [root, *snapshot.descendants(root[:code])] }.select { |entry| entry[:active] && entry[:listable] }
      raise ArgumentError, 'import a taxonomy first (rake souq:taxonomy:import)' if categories.empty?

      locations = Souq::Location.where(active: true).pluck(:id)
      account_ids = seed_accounts
      random = Random.new(42)
      now = Time.current
      inserted = 0

      while inserted < count
        size = [BATCH, count - inserted].min
        rows = Array.new(size) { build_row(random, snapshot, categories, locations, account_ids, now) }
        insert_batch(rows, now)
        inserted += size
        output.puts "[souq:bench:seed] #{inserted}/#{count}"
      end

      ApplicationRecord.connection.execute('ANALYZE statuses, accounts, souq_listings')
    end

    def seed_accounts
      now = Time.current
      rows = Array.new(ACCOUNTS) { |index| { username: "souq_bench_#{index}", created_at: now, updated_at: now } }
      ::Account.insert_all(rows)
      ::Account.where('username LIKE ?', 'souq_bench_%').pluck(:id)
    end

    def build_row(random, snapshot, categories, locations, account_ids, now)
      category = categories.sample(random: random)
      created_at = now - random.rand(DAYS * 86_400).seconds
      priced = random.rand(10) < 8
      {
        id: Mastodon::Snowflake.id_at(created_at),
        account_id: account_ids.sample(random: random),
        created_at: created_at,
        category: category,
        location_id: locations.sample(random: random),
        price_mode: Souq::Listing.price_modes[price_mode(random, priced)],
        price_minor: priced ? random.rand(1..2_000_000) * 100 : nil,
        state: random.rand(20).zero? ? Souq::Listing.states['reserved'] : Souq::Listing.states['active'],
        attribute_values: attribute_values(random, snapshot.schema(category[:code])),
      }
    end

    def price_mode(random, priced)
      return 'on_request' unless priced

      random.rand(2).zero? ? 'fixed' : 'negotiable'
    end

    def attribute_values(random, schema)
      return {} if schema.nil? || schema.invalid?

      schema.attributes.each_with_object({}) do |entry, values|
        value = attribute_value(random, entry)
        values[entry[:code]] = value unless value.nil?
      end
    end

    def attribute_value(random, entry)
      case entry[:data_type]
      when 'single_option' then entry[:options].sample(random: random)&.dig(:code)
      when 'multi_option' then entry[:options].sample(2, random: random).pluck(:code).presence
      when 'integer' then INTEGER_RANGES.fetch(entry[:code], 0..100).then { |range| random.rand(range) }
      when 'decimal' then format('%.2f', random.rand(20.0..2000.0))
      when 'boolean' then random.rand(2).zero?
      end
    end

    def insert_batch(rows, now)
      ApplicationRecord.transaction do
        ::Status.insert_all!(rows.map do |row|
          { id: row[:id], account_id: row[:account_id], text: 'souq bench listing', visibility: ::Status.visibilities['public'],
            local: true, created_at: row[:created_at], updated_at: now }
        end)
        Souq::Listing.insert_all!(rows.map do |row|
          { status_id: row[:id], account_id: row[:account_id], category_id: row[:category][:id], category_code: row[:category][:code],
            local: true, title: 'Bench listing', price_mode: row[:price_mode], price_minor: row[:price_minor],
            currency: row[:price_minor] ? Souq.configuration.default_currency : nil, location_id: row[:location_id], state: row[:state],
            attribute_values: row[:attribute_values], published_at: row[:created_at], created_at: now, updated_at: now }
        end)
      end
    end

    # Runs every typical search `runs` times through Souq::Search::Listings,
    # keeps the SQL of its main query, and returns a Markdown report with the
    # p50/p95 of the whole search and the EXPLAIN (ANALYZE, BUFFERS) output.
    def explain(runs: 30, environment: Rails.env)
      guard!(environment)
      sections = QUERIES.map do |label, params|
        Souq::Current.reset
        Souq::Search::Listings.call(params) # warm the taxonomy cache and the buffers
        timings = Array.new(runs) { measure { Souq::Search::Listings.call(params) } }.sort
        plan = Souq::Search::Listings.new(params).scope.explain(:analyze, :buffers).inspect
        { label: label, params: params, p50: percentile(timings, 0.5), p95: percentile(timings, 0.95), plan: plan }
      end
      render_report(sections)
    end

    def measure
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
    end

    def percentile(sorted, ratio)
      sorted[[(sorted.size * ratio).ceil - 1, 0].max].round(1)
    end

    def render_report(sections)
      count = Souq::Listing.count
      lines = ["# SOUQ search benchmark (#{count} listings, PostgreSQL #{ApplicationRecord.connection.select_value('SHOW server_version')})", '']
      lines << '| Query | p50 (ms) | p95 (ms) |'
      lines << '|---|---:|---:|'
      plans = []
      sections.each do |section|
        lines << "| #{section[:label]} | #{section[:p50]} | #{section[:p95]} |"
        plans.push('', "## #{section[:label]}", '', "Parameters: `#{section[:params].to_query.presence || '(none)'}`", '', '```', section[:plan], '```')
      end
      "#{(lines + plans).join("\n")}\n"
    end
  end
end
