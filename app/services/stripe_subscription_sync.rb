# Stripe の定期支払い(subscription)の状態を、会社(Organization)に写す。
# Webhook は同じ通知が何度も・順番が入れ替わって届くことがあるので、通知の中身ではなく
# Stripe から最新の状態を取り直して上書きする(何回呼んでも同じ結果になる)。
class StripeSubscriptionSync
  def self.call(subscription_id) = new(subscription_id).call

  def initialize(subscription_id)
    @subscription_id = subscription_id
  end

  def call
    subscription = Stripe::Subscription.retrieve(@subscription_id)
    organization = find_organization(subscription)
    return unless organization

    organization.update!(
      stripe_customer_id: customer_id(subscription),
      stripe_subscription_id: subscription.id,
      subscription_status: subscription.status,
      current_period_end: period_end(subscription)
    )
    organization
  end

  private

  def find_organization(subscription)
    organization_id = subscription.metadata&.[]("organization_id")
    Organization.find_by(id: organization_id) ||
      Organization.find_by(stripe_subscription_id: subscription.id) ||
      Organization.find_by(stripe_customer_id: customer_id(subscription))
  end

  def customer_id(subscription)
    customer = subscription.customer
    customer.is_a?(String) ? customer : customer&.id
  end

  # API の版によって、支払いの期間の終わりは subscription 自体か、その明細(items)にある
  def period_end(subscription)
    timestamp = subscription.respond_to?(:current_period_end) && subscription.current_period_end
    timestamp ||= subscription.items&.data&.first&.current_period_end
    timestamp && Time.zone.at(timestamp)
  rescue NoMethodError
    nil
  end
end
