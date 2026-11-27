# frozen_string_literal: true

module Souq
  module REST
    # Serializes the whole taxonomy in one call: markets, the active category
    # tree, the location tree and the taxonomy version (design section 6.1).
    # The envelope is built once per request by Souq::Taxonomy::Reader, so no
    # query is issued here.
    class TaxonomySerializer < ActiveModel::Serializer
      attribute :taxonomy_version
      attribute :markets
      attribute :categories
      attribute :locations
    end
  end
end
