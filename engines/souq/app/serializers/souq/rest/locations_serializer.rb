# frozen_string_literal: true

module Souq
  module REST
    # Serializes the active location tree: regions as roots, cities and areas
    # nested under them (design section 6.1).
    class LocationsSerializer < ActiveModel::Serializer
      attribute :taxonomy_version
      attribute :locations
    end
  end
end
