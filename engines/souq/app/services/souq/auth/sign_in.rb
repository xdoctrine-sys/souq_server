# frozen_string_literal: true

module Souq
  module Auth
    # The SUQ sign-in form: username or e-mail address, and password.
    #
    # The SUQ identity server checks the password. Accounts made before it
    # existed are moved there the first time they sign in: their current
    # Mastodon password is checked here, then their identity is created on the
    # identity server with the same username, e-mail address and password, and
    # the Mastodon password is cleared.
    class SignIn
      def self.call(...)
        new(...).call
      end

      def initialize(params, remote_ip:, keycloak: Keycloak.new)
        @login = params[:login].to_s.strip
        @password = params[:password].to_s
        @remote_ip = remote_ip
        @keycloak = keycloak
      end

      def call
        raise Error.new(:invalid_credentials, status: 401) if @login.blank? || @password.blank?

        claims = @keycloak.authenticate(@login, @password)
        user = claims ? user_for(claims) : migrate_local_user
        raise Error.new(:invalid_credentials, status: 401) if user.nil?

        Session.ensure_functional!(user)
        Session.token_for(user)
      end

      private

      def user_for(claims)
        username = claims['preferred_username'].to_s.downcase
        identity = Session.identity_for(username)
        return identity.user if identity&.user

        # An identity made outside the SUQ forms (for example by an admin).
        # Never matched to an existing account by e-mail address: only the
        # account's own password may link the two, in migrate_local_user.
        raise Error.new(:account_conflict, status: 409) if Account.find_local(username)

        user = Session.build_user(username: username, email: claims['email'].to_s.downcase, locale: claims['locale'].to_s, remote_ip: @remote_ip)
        ApplicationRecord.transaction do
          user.save!
          user.mark_email_as_confirmed!
          Session.link!(user, username)
        end
        user
      rescue ActiveRecord::RecordInvalid
        raise Error.new(:account_conflict, status: 409)
      end

      def migrate_local_user
        user = local_user
        return nil unless user&.valid_password?(@password)
        # Already moved: from then on only the identity server's password counts.
        return nil if Identity.exists?(user: user, provider: Session::PROVIDER)

        username = user.account.username.downcase
        begin
          @keycloak.create_user(username: username, email: user.email, password: @password, email_verified: user.confirmed?, locale: user.locale)
          ApplicationRecord.transaction do
            Session.link!(user, username)
            # The old Mastodon password stops working once the identity
            # server holds it.
            user.update_columns(encrypted_password: '')
          end
        rescue Error => e
          # The identity server refused the copy (for example a username it
          # does not accept). The person still signs in with their account.
          Rails.logger.warn("SUQ sign-in: could not move account #{user.account_id} to the identity server (#{e.details.inspect})")
        end
        user
      end

      def local_user
        if @login.include?('@')
          User.find_by(email: @login.downcase)
        else
          Account.find_local(@login.delete_prefix('@'))&.user
        end
      end
    end
  end
end
