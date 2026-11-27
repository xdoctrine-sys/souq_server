# frozen_string_literal: true

module Souq
  module REST
    # Serializes the active markets and their ordered categories (design
    # section 6.1).
    class MarketsSerializer < ActiveModel::Serializer
      attribute :taxonomy_version
      attribute :markets
    end
  end
end
