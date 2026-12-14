# frozen_string_literal: true

Souq::Engine.routes.draw do
  get '/api/v1/souq/health', to: 'api/v1/health#show'

  # Public, read-only taxonomy API (design section 6.1).
  get '/api/v1/souq/taxonomy', to: 'api/v1/taxonomy#show'
  get '/api/v1/souq/markets', to: 'api/v1/markets#index'
  get '/api/v1/souq/categories', to: 'api/v1/categories#index'
  get '/api/v1/souq/categories/:code/schema', to: 'api/v1/schemas#show'
  get '/api/v1/souq/categories/:code/feed', to: 'api/v1/feeds#category'
  get '/api/v1/souq/markets/:code/feed', to: 'api/v1/feeds#market'
  get '/api/v1/souq/categories/:code', to: 'api/v1/categories#show'
  get '/api/v1/souq/locations', to: 'api/v1/locations#index'

  get '/api/v1/souq/listings', to: 'api/v1/listings#index'
  post '/api/v1/souq/listings', to: 'api/v1/listings#create'
  get '/api/v1/souq/listings/:id', to: 'api/v1/listings#show'
  put '/api/v1/souq/listings/:id', to: 'api/v1/listings#update'
  post '/api/v1/souq/listings/:id/state', to: 'api/v1/listings#state'
  post '/api/v1/souq/listings/:id/renew', to: 'api/v1/listings#renew'
  get '/api/v1/souq/accounts/:account_id/listings', to: 'api/v1/account_listings#index'

  # SUQ sign-in and sign-up forms (ben, 2026-12-14).
  get '/api/v1/souq/auth', to: 'api/v1/auth#show'
  post '/api/v1/souq/auth/sign_in', to: 'api/v1/auth#sign_in'
  post '/api/v1/souq/auth/sign_up', to: 'api/v1/auth#sign_up'

  # Stories (ben, 2026-12-12).
  get '/api/v1/souq/stories', to: 'api/v1/stories#index'
  post '/api/v1/souq/stories', to: 'api/v1/stories#create'

  # Admin pages (design section 6.5), inside Mastodon's admin layout.
  get '/admin/souq', to: redirect('/admin/souq/categories')
  get '/admin/souq/categories', to: 'admin/pages#categories', as: :souq_admin_categories
  get '/admin/souq/attributes', to: 'admin/pages#attributes', as: :souq_admin_attributes
  get '/admin/souq/markets', to: 'admin/pages#markets', as: :souq_admin_markets
  get '/admin/souq/settings', to: 'admin/pages#settings', as: :souq_admin_settings
  get '/admin/souq/assets/sortable.min.js', to: 'admin/assets#sortable', format: false
  get '/admin/souq/assets/admin.js', to: 'admin/assets#script', format: false
  get '/admin/souq/assets/admin.css', to: 'admin/assets#stylesheet', format: false

  # Admin API (design section 6.4), behind `manage_taxonomies`.
  scope '/api/v1/souq/admin', module: 'api/v1/admin', as: 'souq_admin_api' do
    get 'categories', to: 'categories#index'
    post 'categories', to: 'categories#create'
    post 'categories/reorder', to: 'categories#reorder'
    patch 'categories/:id', to: 'categories#update'
    delete 'categories/:id', to: 'categories#destroy'
    post 'categories/:id/move', to: 'categories#move'
    get 'categories/:id/attributes', to: 'categories#rules'
    put 'categories/:id/attributes', to: 'categories#update_rules'

    get 'attribute_definitions', to: 'attribute_definitions#index'
    post 'attribute_definitions', to: 'attribute_definitions#create'
    patch 'attribute_definitions/:id', to: 'attribute_definitions#update'
    post 'attribute_definitions/:attribute_definition_id/options', to: 'attribute_options#create'
    patch 'attribute_definitions/:attribute_definition_id/options/:id', to: 'attribute_options#update'

    get 'markets', to: 'markets#index'
    post 'markets', to: 'markets#create'
    patch 'markets/:id', to: 'markets#update'
    put 'markets/:id/categories', to: 'markets#categories'

    get 'taxonomy/export', to: 'taxonomy#export'
    post 'taxonomy/import', to: 'taxonomy#import'

    patch 'listings/:id', to: 'listings#update'

    get 'settings', to: 'settings#show'
    patch 'settings', to: 'settings#update'
  end
end
