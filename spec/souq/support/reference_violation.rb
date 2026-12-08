# frozen_string_literal: true

# PostgreSQL reports a rejection by an `ON DELETE RESTRICT` / `ON UPDATE RESTRICT`
# foreign key with a version-dependent SQLSTATE:
#
#   * SQLSTATE 23503 (`foreign_key_violation`) on PostgreSQL 16, which Rails maps
#     to `ActiveRecord::InvalidForeignKey`;
#   * SQLSTATE 23001 (`restrict_violation`) on PostgreSQL 18, which Rails does not
#     map, so the very same, fully enforced constraint surfaces as
#     `ActiveRecord::StatementInvalid`.
#
# `expect_reference_violation` therefore asserts the rejection by what PostgreSQL
# actually reported — one of the expected reference-violation SQLSTATEs *and* the
# expected constraint name — instead of the version-dependent ActiveRecord class.
# A SQL error unrelated to the expected reference (a different SQLSTATE, or a
# different constraint) still fails the example.
module SouqReferenceViolation
  # SQLSTATEs that denote a foreign-key / RESTRICT rejection of a statement.
  REFERENCE_SQLSTATES = %w(23503 23001).freeze

  # Asserts that +error+ is the reference violation produced by +constraint+.
  def expect_reference_violation(error, constraint:)
    expect(error).to be_a(ActiveRecord::StatementInvalid)

    cause = error.cause
    expect(cause).to be_a(PG::Error)

    result = cause.result
    expect(result).to be_present

    expect(REFERENCE_SQLSTATES).to include(result.error_field(PG::PG_DIAG_SQLSTATE))
    expect(result.error_field(PG::PG_DIAG_CONSTRAINT_NAME)).to eq(constraint)
  end
end
