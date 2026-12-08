# frozen_string_literal: true

module Souq
  module Schema
    # Replays the effective schema of every category against what the current
    # transaction can see, and raises RuleError on the first write that would
    # leave `/schema` unable to resolve one of them (design section 3.4). Used
    # by the taxonomy import and by the admin writes on definitions and options.
    module Validate
      def self.all!
        catalog = Catalog.load
        rows = Souq::Category.order(:id).pluck(:id, :code, :ancestor_ids)
        categories = Resolve.categories_from_rows(rows)
        issues = rows.flat_map do |_id, code, _ancestor_ids|
          Resolve.for_category(catalog: catalog, categories: categories, category: categories.fetch(code)).issues
        end
        raise RuleError, issues if issues.any?
      end
    end
  end
end
