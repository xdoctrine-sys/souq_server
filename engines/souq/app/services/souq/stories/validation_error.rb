# frozen_string_literal: true

module Souq
  module Stories
    # Raised when a story request is rejected; `details` is keyed by the
    # request field name, like Souq::Listings::ValidationError.
    class ValidationError < Souq::Listings::ValidationError; end
  end
end
