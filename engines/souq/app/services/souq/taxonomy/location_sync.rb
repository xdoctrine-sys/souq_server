# frozen_string_literal: true

module Souq
  module Taxonomy
    # Applies the `locations` section of a taxonomy document. It runs inside
    # the importer transaction, after the category tree advisory lock (the
    # location ancestry trigger takes the same lock at commit).
    #
    # Same contract as the categories: rows are matched by code, an absent code
    # is deactivated and never deleted, and a move rewrites parent, ancestors
    # and depth together, parents first, for every descendant.
    class LocationSync
      FIELDS = %w(name_en name_ar kind position active).freeze

      def initialize(document)
        @document = document
        @existing = Location.order(:id).lock.index_by(&:code)
        @code_by_id = @existing.values.to_h { |row| [row.id, row.code] }
      end

      def report
        created = []
        updated = []
        unchanged = []
        @document.locations.each do |entry|
          row = @existing[entry['code']]
          if row.nil?
            created << entry['code']
          elsif changed?(row, entry)
            updated << entry['code']
          else
            unchanged << entry['code']
          end
        end
        desired = @document.location_codes.to_set
        deactivated = @existing.values.select { |row| row.active? && !desired.include?(row.code) }.map(&:code)
        Report::Section.new(created: created, updated: updated, deactivated: deactivated, unchanged: unchanged)
      end

      def apply!
        rows = {}
        ordered.each do |entry|
          row = @existing[entry['code']]
          parent = entry['parent_code'] ? rows.fetch(entry['parent_code']) : nil
          fields = FIELDS.index_with { |field| entry[field] }
          if row
            reparent(row, parent) if row.parent_id != parent&.id || row.ancestor_ids != expected_ancestors(parent)
            row.assign_attributes(fields)
            row.save! if row.changed?
          else
            row = Location.create!(fields.merge('code' => entry['code'], 'parent' => parent))
          end
          rows[entry['code']] = row
        end
        deactivate_absent
      end

      private

      def changed?(row, entry)
        @code_by_id[row.parent_id] != entry['parent_code'] || FIELDS.any? { |field| row.public_send(field) != entry[field] }
      end

      def ordered
        by_code = @document.locations.index_by { |entry| entry['code'] }
        @document.locations.each_with_index.sort_by do |entry, index|
          depth = 0
          parent = entry['parent_code']
          while parent
            depth += 1
            parent = by_code.fetch(parent)['parent_code']
          end
          [depth, index]
        end.map(&:first)
      end

      def expected_ancestors(parent)
        parent ? parent.ancestor_ids + [parent.id] : []
      end

      def reparent(row, parent)
        row.parent = parent
        row.ancestor_ids = expected_ancestors(parent)
        row.depth = row.ancestor_ids.size
      end

      # Absent rows keep their parent but follow a moved ancestor; they are
      # walked parents first so each one reads the rewritten path above it.
      def deactivate_absent
        desired = @document.location_codes.to_set
        absent = @existing.values.reject { |row| desired.include?(row.code) }
        absent.sort_by { |row| [row.depth, row.id] }.each do |row|
          parent = row.parent_id ? @existing[@code_by_id[row.parent_id]] : nil
          reparent(row, parent) if row.ancestor_ids != expected_ancestors(parent)
          row.active = false if row.active?
          row.save! if row.changed?
        end
      end
    end
  end
end
