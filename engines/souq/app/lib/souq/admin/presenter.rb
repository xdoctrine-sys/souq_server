# frozen_string_literal: true

module Souq
  module Admin
    # JSON shapes of the admin API. Ids are strings, like the rest of the
    # Mastodon API, and every row carries what the admin UI needs to write it
    # back (lock_version for a category).
    module Presenter
      CATEGORY_FIELDS = %w(code name_en name_ar description_en description_ar icon cover_url color hashtag hashtag_ar position depth active listable lock_version).freeze
      MARKET_FIELDS = %w(code name_en name_ar description_en description_ar icon cover_url color position active).freeze

      module_function

      def category_tree(rows)
        by_parent = rows.group_by(&:parent_id)
        build = lambda do |parent_id|
          by_parent.fetch(parent_id, []).sort_by { |row| [row.position, row.id] }.map { |row| category(row).merge('children' => build.call(row.id)) }
        end
        build.call(nil)
      end

      def category(row)
        row.attributes.slice(*CATEGORY_FIELDS).merge('id' => row.id.to_s, 'parent_id' => row.parent_id&.to_s)
      end

      def market(row)
        row.attributes.slice(*MARKET_FIELDS).merge(
          'id' => row.id.to_s,
          'categories' => row.market_categories.sort_by { |link| [link.position, link.id] }.map { |link| link.category.code }
        )
      end

      def definition(row)
        {
          'id' => row.id.to_s, 'code' => row.code, 'name_en' => row.name_en, 'name_ar' => row.name_ar,
          'data_type' => row.data_type, 'unit' => row.unit, 'min_value' => number(row.min_value), 'max_value' => number(row.max_value),
          'max_length' => row.max_length, 'depends_on' => row.depends_on&.code, 'filter_widget' => row.filter_widget,
          'searchable' => row.searchable, 'position' => row.position, 'active' => row.active,
          'options' => row.options.sort_by { |option| [option.position, option.id] }.map { |option| option(option) }
        }
      end

      def option(row)
        {
          'id' => row.id.to_s, 'code' => row.code, 'parent_code' => row.parent_option&.code,
          'name_en' => row.name_en, 'name_ar' => row.name_ar, 'position' => row.position, 'active' => row.active
        }
      end

      def rule(row)
        {
          'definition' => row.definition.code, 'mode' => row.mode, 'required' => row.required,
          'position' => row.position, 'config' => row.config, 'condition' => row.condition
        }
      end

      def number(value)
        return if value.nil?

        value.frac.zero? ? value.to_i : value.to_f
      end
    end
  end
end
