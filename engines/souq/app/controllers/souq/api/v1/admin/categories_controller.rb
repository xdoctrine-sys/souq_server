# frozen_string_literal: true

# Admin category tree (design section 6.4). Every write goes through the T2
# services (Souq::Categories::*) and the T6 rule services.
class Souq::Api::V1::Admin::CategoriesController < Souq::Api::V1::Admin::BaseController
  CREATE_KEYS = %w(code name_en name_ar description_en description_ar icon cover_url color hashtag hashtag_ar active listable parent_id position).freeze

  def index
    rows = Souq::Category.order(:position, :id).to_a
    render json: { taxonomy_version: taxonomy_version, categories: Souq::Admin::Presenter.category_tree(rows) }
  end

  def create
    attributes = body.slice(*Souq::Categories::Create::FIELDS.map(&:to_s)).symbolize_keys
    reject_unknown!(body.keys - CREATE_KEYS)
    result = Souq::Categories::Create.call(account: current_account, parent: body['parent_id'], position: integer_or_nil(body['position'], 'position'), **attributes)
    render_category(result, status: 201)
  end

  def update
    reject_unknown!(body.keys - Souq::Categories::Update::FIELDS.map(&:to_s) - %w(lock_version))
    attributes = body.slice(*Souq::Categories::Update::FIELDS.map(&:to_s)).symbolize_keys
    result = Souq::Categories::Update.call(account: current_account, category: params[:id], lock_version: required_lock_version, **attributes)
    render_category(result)
  end

  def move
    result = Souq::Categories::Move.call(
      account: current_account, category: params[:id], new_parent: body['parent_id'],
      lock_version: required_lock_version, position: integer_or_nil(body['position'], 'position')
    )
    render_category(result)
  end

  def reorder
    ids = body['ordered_ids']
    raise Souq::Admin::ValidationError, { ordered_ids: ['must be an array of category ids'] } unless ids.is_a?(Array) && ids.all? { |id| id.to_s.match?(/\A\d+\z/) }

    result = Souq::Categories::Reorder.call(account: current_account, parent: body['parent_id'], ordered_ids: ids.map { |id| Integer(id.to_s, 10) })
    render json: { changed: result.changed?, taxonomy_version: result.taxonomy_version || taxonomy_version }
  end

  def destroy
    result = Souq::Categories::Destroy.call(account: current_account, category: params[:id], lock_version: required_lock_version)
    render json: { changed: true, taxonomy_version: result.taxonomy_version }
  end

  def rules
    category = find_category
    render json: rules_payload(category)
  end

  def update_rules
    category = find_category
    result = Souq::Schema::Rules::Replace.call(account: current_account, category: category.id, rules: body['rules'])
    render json: rules_payload(category).merge(
      changed: result.changed?,
      warnings: result.warnings.map { |warning| { category: warning.category, attribute: warning.attribute, code: warning.code, message: warning.message } }
    )
  end

  private

  def find_category
    reference = params[:id].to_s
    category = reference.match?(/\A\d+\z/) ? Souq::Category.find_by(id: reference) : Souq::Category.find_by(code: reference)
    category || raise(ActiveRecord::RecordNotFound)
  end

  # The admin API always sends the version it read (T2 report, point 1).
  def required_lock_version
    integer_or_nil(body['lock_version'], 'lock_version') || raise(Souq::Admin::ValidationError, { lock_version: ['is required'] })
  end

  def integer_or_nil(value, field)
    return if value.nil?
    return value if value.is_a?(Integer)
    return Integer(value, 10) if value.is_a?(String) && value.match?(/\A\d+\z/)

    raise Souq::Admin::ValidationError, { field => ['must be an integer'] }
  end

  def reject_unknown!(keys)
    raise(Souq::Admin::ValidationError, keys.index_with { ['cannot be supplied'] }) if keys.any?
  end

  def render_category(result, status: 200)
    render json: {
      changed: result.changed?,
      taxonomy_version: result.taxonomy_version || taxonomy_version,
      category: Souq::Admin::Presenter.category(result.category),
    }, status: status
  end

  def rules_payload(category)
    Souq::Current.taxonomy_snapshot = nil
    schema = Souq::TaxonomyCache.schema(category.code)
    {
      taxonomy_version: taxonomy_version,
      category: Souq::Admin::Presenter.category(category.reload),
      rules: Souq::CategoryAttribute.where(category_id: category.id).includes(:definition).order(:id).map { |rule| Souq::Admin::Presenter.rule(rule) },
      schema: schema&.attributes || [],
    }
  end
end
