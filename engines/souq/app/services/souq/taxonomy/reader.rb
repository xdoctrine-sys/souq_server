# frozen_string_literal: true

module Souq
  module Taxonomy
    # Assembles the read-only views of the public taxonomy API (design section
    # 6.1) from one immutable snapshot. It only reads: no method here writes to
    # the database, the snapshot or any cache.
    #
    # The category tree, the breadcrumbs and the market category lists are
    # resolved from the in-memory snapshot, so their cost never depends on the
    # size of the tree and no query is issued per node.
    #
    # Markets and locations are only partly carried by the snapshot (design
    # section 8.1 stores the category tree, the location labels, the attribute
    # catalog and the resolved schemas): a snapshot location entry holds its
    # labels only, while the public view also needs its `kind`, its parent and
    # its `active` flag, and markets are not in the snapshot at all. Both are
    # therefore read with a constant number of queries, never one per node.
    class Reader
      def initialize(snapshot)
        @snapshot = snapshot
      end

      # GET /api/v1/souq/taxonomy — the whole taxonomy in one call.
      def taxonomy
        {
          taxonomy_version: @snapshot.version,
          markets: markets,
          categories: category_tree,
          locations: locations,
        }
      end

      # GET /api/v1/souq/markets
      def markets_view
        { taxonomy_version: @snapshot.version, markets: markets }
      end

      # GET /api/v1/souq/categories — `nil` when `root_code` is unknown or
      # inactive so the controller can answer 404.
      def categories_view(root_code: nil, flat: false)
        if root_code
          entry = visible_category(root_code)
          return if entry.nil?

          { taxonomy_version: @snapshot.version, categories: flat ? flat_from(entry) : [category_node(entry)] }
        else
          { taxonomy_version: @snapshot.version, categories: flat ? flat_tree : category_tree }
        end
      end

      # GET /api/v1/souq/categories/:code — `nil` when the code is unknown or
      # inactive so the controller can answer 404.
      def category_view(code)
        entry = visible_category(code)
        return if entry.nil?

        {
          taxonomy_version: @snapshot.version,
          category: category_summary(entry),
          ancestors: @snapshot.ancestors(entry[:code]).map { |ancestor| category_summary(ancestor) },
          children: visible_children(entry).map { |child| category_summary(child) },
        }
      end

      # GET /api/v1/souq/locations
      def locations_view
        { taxonomy_version: @snapshot.version, locations: locations }
      end

      private

      def version
        @snapshot.version
      end

      # A category is visible for the public when it is active. A descendant of
      # an inactive category is unreachable from the tree and therefore never
      # rendered, but an active descendant stays reachable by its own code, as
      # the category schema endpoint already answers `active` alone.
      def visible?(entry)
        entry.present? && entry[:active]
      end

      def visible_category(code)
        entry = @snapshot.category(code)
        entry if visible?(entry)
      end

      def visible_children(entry)
        @snapshot.children(entry[:code]).select { |child| visible?(child) }
      end

      # The public shape of one category: both labels, the breadcrumb as codes
      # (same shape as the category schema and the listing serializer), the
      # depth and the "a listing can be created here" flag.
      def category_summary(entry)
        {
          code: entry[:code],
          name_en: entry[:name_en],
          name_ar: entry[:name_ar],
          path: entry[:path],
          depth: entry[:depth],
          listable: entry[:listable],
        }
      end

      def category_node(entry)
        category_summary(entry).merge(children: visible_children(entry).map { |child| category_node(child) })
      end

      def category_tree
        @snapshot.roots.select { |entry| visible?(entry) }.map { |entry| category_node(entry) }
      end

      # Depth-first flattening of the visible tree: a node always comes before
      # its children, and every sibling list keeps the `position, id` order.
      def flat_from(entry)
        [category_summary(entry)] + visible_children(entry).flat_map { |child| flat_from(child) }
      end

      def flat_tree
        @snapshot.roots.select { |entry| visible?(entry) }.flat_map { |entry| flat_from(entry) }
      end

      def markets
        rows = Souq::Market.where(active: true).order(:position, :id).to_a
        links = Souq::MarketCategory.where(market_id: rows.map(&:id)).order(:position, :id).group_by(&:market_id)
        rows.map { |market| market_hash(market, links.fetch(market.id, [])) }
      end

      def market_hash(market, links)
        {
          code: market.code,
          name_en: market.name_en,
          name_ar: market.name_ar,
          description_en: market.description_en,
          description_ar: market.description_ar,
          icon: market.icon,
          cover_url: market.cover_url,
          color: market.color,
          position: market.position,
          categories: links.filter_map { |link| market_category(link) },
        }
      end

      # The linked categories are ordered by the market link position and are
      # rendered as summaries: the full tree is served separately by
      # `/categories` and by the `categories` key of `/taxonomy`.
      def market_category(link)
        entry = @snapshot.category_by_id(link.category_id)
        return unless visible?(entry)

        category_summary(entry).merge(featured: link.featured, cover_url: link.cover_url.presence)
      end

      def locations
        rows = Souq::Location.order(:position, :id).to_a
        children = rows.group_by(&:parent_id)
        children.fetch(nil, []).select(&:active).map { |row| location_node(row, children) }
      end

      def location_node(row, children)
        {
          code: row.code,
          name_en: row.name_en,
          name_ar: row.name_ar,
          kind: row.kind,
          children: children.fetch(row.id, []).select(&:active).map { |child| location_node(child, children) },
        }
      end
    end
  end
end
