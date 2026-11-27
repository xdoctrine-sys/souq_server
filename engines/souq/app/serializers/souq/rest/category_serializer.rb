# frozen_string_literal: true

module Souq
  module REST
    # Serializes one category with its breadcrumb (root first) and its active
    # children (design section 6.1).
    class CategorySerializer < ActiveModel::Serializer
      attribute :taxonomy_version
      attribute :category
      attribute :ancestors
      attribute :children
    end
  end
end
