# Stripe からの通知(Webhook)。ログイン・CSRF の確認は外し、代わりに Stripe の署名を確かめる。
# 支払いの登録・更新・解約を受けて、会社の支払いの状態を Stripe と同じにする。
class StripeWebhooksController < ApplicationController
  allow_unauthenticated_access
  skip_forgery_protection
  skip_before_action :set_work_date, :follow_running_night_shift

  SUBSCRIPTION_EVENTS = %w[customer.subscription.created customer.subscription.updated customer.subscription.deleted].freeze

  def create
    event = Stripe::Webhook.construct_event(request.body.read, request.headers["Stripe-Signature"], Billing.webhook_secret.to_s)

    case event.type
    when "checkout.session.completed"
      checkout_completed(event.data.object)
    when *SUBSCRIPTION_EVENTS
      StripeSubscriptionSync.call(event.data.object.id)
    end
    head :ok
  rescue JSON::ParserError, Stripe::SignatureVerificationError
    head :bad_request
  end

  private

  def checkout_completed(session)
    organization = Organization.find_by(id: session.client_reference_id)
    return unless organization && session.subscription

    organization.update!(stripe_customer_id: session.customer)
    StripeSubscriptionSync.call(session.subscription)
  end

  def modern_browser_required? = false
end
