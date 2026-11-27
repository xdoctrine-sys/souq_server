# frozen_string_literal: true

module Souq
  module REST
    # Serializes the active category tree, or a flat ordered list of the active
    # categories, or the subtree under `?root=CODE` (design section 6.1).
    class CategoriesSerializer < ActiveModel::Serializer
      attribute :taxonomy_version
      attribute :categories
    end
  end
end
