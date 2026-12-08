# frozen_string_literal: true

module Souq
  module Taxonomy
    # Produces the versioned document the importer accepts (plan T3, design 7.3).
    #
    # The output is deterministic: markets are ordered by position, categories
    # are walked depth first by position, so exporting the same database twice
    # gives the same document and an export can be re-imported as is. Nothing is
    # invented: a missing value stays null and no label is defaulted.
    class Exporter
      def self.call(...)
        new.call(...)
      end

      def call
        @categories = Category.order(:position, :id).to_a
        @code_by_id = @categories.to_h { |row| [row.id, row.code] }
        {
          'format_version' => Document::FORMAT_VERSION,
          'taxonomy_version' => read_version,
          'markets' => markets,
          'categories' => ordered_categories,
          'attributes' => attributes,
          'locations' => ordered_locations,
        }
      end

      private

      # The version is read directly, without building a snapshot: an export
      # only needs the number (design 8.1, the database is the single source).
      def read_version
        Setting.uncached { Setting.where(id: 1).pick(:taxonomy_version) } || TaxonomyCache::BOOTSTRAP_VERSION
      end

      def markets
        Market.includes(:market_categories).order(:position, :id).map { |row| market_hash(row) }
      end

      def ordered_categories
        by_parent = @categories.group_by(&:parent_id)
        walk(by_parent, nil).map { |row| category_hash(row) }
      end

      def walk(by_parent, parent_id)
        by_parent.fetch(parent_id, []).flat_map { |row| [row, *walk(by_parent, row.id)] }
      end

      def ordered_locations
        rows = Location.order(:position, :id).to_a
        code_by_id = rows.to_h { |row| [row.id, row.code] }
        walk(rows.group_by(&:parent_id), nil).map do |row|
          {
            'code' => row.code,
            'parent_code' => code_by_id[row.parent_id],
            'name_en' => row.name_en,
            'name_ar' => row.name_ar,
            'kind' => row.kind,
            'position' => row.position,
            'active' => row.active,
          }
        end
      end

      # Definitions by position then code; options by position then id; rules
      # in the depth-first category order, so the output is stable.
      def attributes
        definitions = AttributeDefinition.order(:position, :code).to_a
        code_by_id = definitions.to_h { |row| [row.id, row.code] }
        options = AttributeOption.order(:position, :id).to_a
        option_code_by_id = options.to_h { |row| [row.id, row.code] }
        options_by_definition = options.group_by(&:definition_id)
        category_rank = walk(@categories.group_by(&:parent_id), nil).each_with_index.to_h { |row, index| [row.id, index] }
        rules_by_definition = CategoryAttribute.all.sort_by { |rule| [category_rank.fetch(rule.category_id), rule.id] }.group_by(&:definition_id)
        definitions.map do |row|
          definition_hash(row, code_by_id).merge(
            'options' => options_by_definition.fetch(row.id, []).map { |option| option_hash(option, option_code_by_id) },
            'rules' => rules_by_definition.fetch(row.id, []).map { |rule| rule_hash(rule) }
          )
        end
      end

      def definition_hash(row, code_by_id)
        {
          'code' => row.code,
          'name_en' => row.name_en,
          'name_ar' => row.name_ar,
          'data_type' => row.data_type,
          'unit' => row.unit,
          'min_value' => number(row.min_value),
          'max_value' => number(row.max_value),
          'max_length' => row.max_length,
          'depends_on' => code_by_id[row.depends_on_id],
          'filter_widget' => row.filter_widget,
          'searchable' => row.searchable,
          'position' => row.position,
          'active' => row.active,
        }
      end

      def option_hash(row, option_code_by_id)
        {
          'code' => row.code,
          'parent_code' => option_code_by_id[row.parent_option_id],
          'name_en' => row.name_en,
          'name_ar' => row.name_ar,
          'position' => row.position,
          'active' => row.active,
        }
      end

      def rule_hash(row)
        {
          'category' => @code_by_id[row.category_id],
          'mode' => row.mode,
          'required' => row.required,
          'position' => row.position,
          'config' => row.config,
          'condition' => row.condition,
        }
      end

      # A decimal column comes back as BigDecimal; JSON has no such type, so a
      # whole value is written as an integer and any other as a float.
      def number(value)
        return if value.nil?

        value.frac.zero? ? value.to_i : value.to_f
      end

      def market_hash(row)
        {
          'code' => row.code,
          'name_en' => row.name_en,
          'name_ar' => row.name_ar,
          'description_en' => row.description_en,
          'description_ar' => row.description_ar,
          'icon' => row.icon,
          'cover_url' => row.cover_url,
          'color' => row.color,
          'position' => row.position,
          'active' => row.active,
          'categories' => row.market_categories.sort_by { |link| [link.position, link.id] }.map { |link| @code_by_id[link.category_id] },
        }
      end

      def category_hash(row)
        {
          'code' => row.code,
          'parent_code' => @code_by_id[row.parent_id],
          'name_en' => row.name_en,
          'name_ar' => row.name_ar,
          'description_en' => row.description_en,
          'description_ar' => row.description_ar,
          'icon' => row.icon,
          'cover_url' => row.cover_url,
          'color' => row.color,
          'hashtag' => row.hashtag,
          'hashtag_ar' => row.hashtag_ar,
          'position' => row.position,
          'active' => row.active,
          'listable' => row.listable,
        }
      end
    end
  end
end
