# frozen_string_literal: true

# The SUQ sign-in and sign-up forms (ben, 2026-12-14). The SUQ app calls these
# from its own forms; the SUQ identity server (Keycloak) stays behind them and
# is never shown.
#
#   GET  /api/v1/souq/auth          { enabled, sign_up }
#   POST /api/v1/souq/auth/sign_in  login, password
#   POST /api/v1/souq/auth/sign_up  username, email, password, phone_number, locale
#
# Both POSTs answer an access token for the "SUQ" application, like
# POST /oauth/token, plus the server's push key (`vapid_key`). Errors answer
# `{ error, details }` with stable codes the app translates.
class Souq::Api::V1::AuthController < Api::BaseController
  include RegistrationHelper

  skip_before_action :require_authenticated_user!
  skip_before_action :require_not_suspended!

  rescue_from Souq::Auth::Error do |error|
    render json: { error: error.code, details: error.details }, status: error.status
  end

  rescue_from Souq::Auth::Keycloak::Unavailable, HTTP::Error do |error|
    Rails.logger.error("SUQ sign-in: identity server unavailable (#{error.message})")
    render json: { error: 'unavailable', details: {} }, status: 503
  end

  def show
    enabled = Souq::Auth::Keycloak.configured?
    render json: { enabled: enabled, sign_up: enabled && allowed_registration?(request.remote_ip, nil) }
  end

  def sign_in
    render_token Souq::Auth::SignIn.call(params.permit(:login, :password), remote_ip: request.remote_ip)
  end

  def sign_up
    render_token Souq::Auth::SignUp.call(params.permit(:username, :email, :password, :phone_number, :locale), remote_ip: request.remote_ip)
  end

  private

  def render_token(token)
    render json: {
      access_token: token.token,
      token_type: 'Bearer',
      scope: token.scopes.to_s,
      created_at: token.created_at.to_i,
      vapid_key: Rails.configuration.x.vapid.public_key,
    }
  end
end
