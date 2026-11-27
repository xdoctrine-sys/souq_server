# frozen_string_literal: true

module Souq
  module REST
    # Plain data holder for the read-only taxonomy responses (design section
    # 6.1). Every member is the top-level key of one response, already built as
    # JSON-ready data by Souq::Taxonomy::Reader, so the serializers only name
    # the fields and never touch the database or an association.
    Envelope = Struct.new(
      :taxonomy_version, :markets, :categories, :category, :ancestors, :children, :locations,
      keyword_init: true
    ) do
      extend ActiveModel::Naming

      # ActiveModelSerializers resolves a declared attribute through
      # `read_attribute_for_serialization`: it calls the serializer reader when
      # one exists and otherwise delegates to the object (see
      # ActiveModel::Serializer#read_attribute_for_serialization). A bare
      # Struct answers neither, so the members are exposed here, exactly as
      # ActiveModel::Serialization does for a plain object.
      def read_attribute_for_serialization(attribute)
        public_send(attribute)
      end
    end
  end
end
