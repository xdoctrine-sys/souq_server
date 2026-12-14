# frozen_string_literal: true

require_relative 'db_objects'
require_relative 'configuration'

module Souq
  class Engine < ::Rails::Engine
    isolate_namespace Souq

    initializer 'souq.configuration' do
      Souq.configuration
    end

    initializer 'souq.schema_loader' do
      ActiveRecord::Tasks::DatabaseTasks.prepend(Souq::DbObjects::SchemaLoader)
    end

    initializer 'souq.append_migrations' do |app|
      app.config.paths['db/migrate'].concat(config.paths['db/migrate'].expanded) unless app.root == root
    end

    # The SUQ sign-in and sign-up forms, per IP address, like Mastodon's own
    # /auth throttles in config/initializers/rack_attack.rb.
    initializer 'souq.auth_throttles' do
      config.after_initialize do
        Rack::Attack.throttle('throttle_souq_sign_in/ip', limit: 25, period: 5.minutes) do |req|
          req.throttleable_remote_ip if req.post? && req.path == '/api/v1/souq/auth/sign_in'
        end
        Rack::Attack.throttle('throttle_souq_sign_up/ip', limit: 5, period: 30.minutes) do |req|
          req.throttleable_remote_ip if req.post? && req.path == '/api/v1/souq/auth/sign_up'
        end
      end
    end

    initializer 'souq.mount_routes' do |app|
      app.routes.prepend do
        mount Souq::Engine => '/'
      end
    end
  end
end
