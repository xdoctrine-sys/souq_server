# frozen_string_literal: true

module Souq
  module Admin
    # Answered 409: a write refused because of the current state (for example
    # a category that still has children), with its reason as the message.
    class ConflictError < StandardError; end
  end
end
