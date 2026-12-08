# frozen_string_literal: true

module Souq
  module Admin
    # Replaces the curated, ordered category list of a market (design 6.4).
    # Only links are created, reordered or removed; no category is touched.
    class SetMarketCategories < Write
      def call(account:, market:, categories:)
        write(account: account) do
          raise ValidationError, { categories: ['must be an array of category ids or codes'] } unless categories.is_a?(Array) && categories.all? { |item| item.is_a?(String) || item.is_a?(Integer) }

          row = SaveMarket.find(market)
          desired = categories.map { |reference| find_category(reference) }
          raise ValidationError, { categories: ['must not contain duplicates'] } if desired.uniq.size != desired.size

          current = row.market_categories.order(:position, :id).to_a
          before = current.map { |link| link.category.code }
          changed = apply(row, current.index_by(&:category_id), desired)
          next { market: row, changed: false } unless changed

          version = record!(action: 'update', target: row, before: { 'categories' => before }, after: { 'categories' => desired.map(&:code) })
          { market: row, changed: true, taxonomy_version: version }
        end
      end

      private

      def apply(market, current, desired)
        changed = false
        desired.each_with_index do |category, position|
          link = current.delete(category.id)
          if link.nil?
            MarketCategory.create!(market: market, category: category, position: position)
            changed = true
          elsif link.position != position
            link.update!(position: position)
            changed = true
          end
        end
        current.each_value do |link|
          link.destroy!
          changed = true
        end
        changed
      end

      def find_category(reference)
        row = reference.to_s.match?(/\A\d+\z/) ? Category.find_by(id: reference) : Category.find_by(code: reference.to_s)
        row || raise(ValidationError, { categories: ["references unknown category #{reference}"] })
      end
    end
  end
end
