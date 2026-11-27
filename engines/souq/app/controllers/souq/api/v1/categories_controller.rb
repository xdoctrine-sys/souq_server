# frozen_string_literal: true

# Public, read-only category navigation (design section 6.1):
# - `index` serves the active tree, or a flat ordered list with `?flat=true`,
#   or the subtree under `?root=CODE`;
# - `show` serves one category with its breadcrumb and its active children.
# An unknown or inactive code answers 404, like the category schema endpoint.
class Souq::Api::V1::CategoriesController < Souq::Api::V1::TaxonomyBaseController
  def index
    root = params[:root].presence
    flat = flat_param
    view = reader.categories_view(root_code: root, flat: flat)

    return render_category_not_found if view.nil?
    return unless public_read(['categories', root.to_s, flat])

    render json: envelope(view), serializer: Souq::REST::CategoriesSerializer
  end

  def show
    code = params[:code]
    view = reader.category_view(code)

    return render_category_not_found if view.nil?
    return unless public_read(['category', code])

    render json: envelope(view), serializer: Souq::REST::CategorySerializer
  end

  private

  def flat_param
    ActiveModel::Type::Boolean.new.cast(params[:flat]) == true
  end
end
