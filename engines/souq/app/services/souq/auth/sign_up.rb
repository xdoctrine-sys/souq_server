# frozen_string_literal: true

module Souq
  module Auth
    # The SUQ sign-up form: username, password, e-mail address and mobile
    # number. The SUQ identity server keeps the identity (password, mobile);
    # this server keeps the Mastodon account linked to it.
    class SignUp
      include RegistrationHelper

      def self.call(...)
        new(...).call
      end

      def initialize(params, remote_ip:, keycloak: Keycloak.new)
        @username = params[:username].to_s.strip.downcase
        @email = params[:email].to_s.strip.downcase
        @password = params[:password].to_s
        @phone_number = params[:phone_number].to_s.gsub(/[\s\-().]/, '')
        @locale = params[:locale].to_s
        @remote_ip = remote_ip
        @keycloak = keycloak
      end

      def call
        raise Error.new(:registrations_closed, status: 403) unless allowed_registration?(@remote_ip, nil)

        validate!
        keycloak_id = @keycloak.create_user(username: @username, email: @email, password: @password, phone_number: @phone_number, locale: @locale)

        begin
          user = ApplicationRecord.transaction do
            @user.save!
            @user.mark_email_as_confirmed!
            Session.link!(@user, @username)
            @user
          end
        rescue
          @keycloak.delete_user(keycloak_id)
          raise
        end

        Session.ensure_functional!(user)
        Session.token_for(user)
      end

      private

      # Checks everything on this side first, so the identity server never
      # keeps an account this server would refuse.
      def validate!
        details = Hash.new { |hash, key| hash[key] = [] }
        details[:username] << 'invalid' unless Session::USERNAME.match?(@username)
        details[:email] << 'blank' if @email.blank?
        details[:password] << 'too_short' if @password.length < 8
        details[:password] << 'too_long' if @password.length > 72
        details[:phone_number] << 'invalid' unless Session::PHONE_NUMBER.match?(@phone_number)

        @user = Session.build_user(username: @username, email: @email, locale: @locale, remote_ip: @remote_ip)
        @user.valid?
        @user.errors.each do |error|
          field = case error.attribute.to_s
                  when 'email' then :email
                  when /\Aaccount\.username\z/, 'account' then :username
                  else next
                  end
          details[field] << (error.type == :taken ? 'taken' : 'invalid')
        end

        details[:username] << 'taken' if Account.find_local(@username) && details[:username].exclude?('taken')
        details.each_value(&:uniq!)
        raise Error.new(:validation_failed, details: details.to_h) if details.any?
      end
    end
  end
end
