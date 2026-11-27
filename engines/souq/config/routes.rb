# frozen_string_literal: true

Souq::Engine.routes.draw do
  get '/api/v1/souq/health', to: 'api/v1/health#show'

  # Public, read-only taxonomy API (design section 6.1).
  get '/api/v1/souq/taxonomy', to: 'api/v1/taxonomy#show'
  get '/api/v1/souq/markets', to: 'api/v1/markets#index'
  get '/api/v1/souq/categories', to: 'api/v1/categories#index'
  get '/api/v1/souq/categories/:code/schema', to: 'api/v1/schemas#show'
  get '/api/v1/souq/categories/:code', to: 'api/v1/categories#show'
  get '/api/v1/souq/locations', to: 'api/v1/locations#index'

  post '/api/v1/souq/listings', to: 'api/v1/listings#create'
  get '/api/v1/souq/listings/:id', to: 'api/v1/listings#show'
  put '/api/v1/souq/listings/:id', to: 'api/v1/listings#update'
  post '/api/v1/souq/listings/:id/state', to: 'api/v1/listings#state'
end
