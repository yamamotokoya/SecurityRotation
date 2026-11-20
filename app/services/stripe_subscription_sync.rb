# Stripe の定期支払い(subscription)の状態を、会社(Organization)に写す。
# Webhook は同じ通知が何度も・順番が入れ替わって届くことがあるので、通知の中身ではなく
# Stripe から最新の状態を取り直して上書きする(何回呼んでも同じ結果になる)。
# 「期間の終わりに解約」の予定が入った・取り消されたときは、管理者にお知らせのメールを送る。
# メールは保存済みの値と最新の値を比べて変わったときだけ送るので、同じ通知が2回来ても1通。
# アンケートで試用を延ばした会社の定期支払いが、まだ延ばす前の試用の終わりのままなら、ずらすジョブを積む
# (支払いの画面を開いたまま延ばし、そのあと申し込みを済ませたとき。Checkout には延ばす前の終わりが入っている)
class StripeSubscriptionSync
  def self.call(subscription_id) = new(subscription_id).call

  def initialize(subscription_id)
    @subscription_id = subscription_id
  end

  def call
    subscription = Stripe::Subscription.retrieve(@subscription_id)
    organization = find_organization(subscription)
    return unless organization

    change = nil
    # 同時に2本の通知が届いても、比べて書き込むまでを1本ずつにする
    organization.with_lock do
      was_scheduled = organization.cancel_scheduled?
      organization.update!(
        stripe_customer_id: customer_id(subscription),
        stripe_subscription_id: subscription.id,
        subscription_status: subscription.status,
        current_period_end: period_end(subscription),
        **cancel_attributes(subscription)
      )
      change = cancel_change(was_scheduled, organization)
    end
    notify(organization, change) if change
    extend_stripe_trial(organization, subscription)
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

  # API の版によって cancel_at_period_end が無く、cancel_at だけが入ることがあるので、どちらかがあれば解約予定
  def cancel_attributes(subscription)
    scheduled = subscription[:cancel_at_period_end] == true || subscription[:cancel_at].present?
    return { cancel_at_period_end: false, cancel_at: nil } unless scheduled

    cancel_at = subscription[:cancel_at]
    { cancel_at_period_end: true, cancel_at: cancel_at ? Time.zone.at(cancel_at) : period_end(subscription) }
  end

  # 解約予定が入った(:scheduled)・取り消された(:reverted)。終わる日が来て解約されたときは送らない
  def cancel_change(was_scheduled, organization)
    now_scheduled = organization.cancel_scheduled?
    return :scheduled if !was_scheduled && now_scheduled
    return :reverted if was_scheduled && !now_scheduled && organization.paid?

    nil
  end

  # 延ばした試用の終わり(trial_ends_at)より前に Stripe の試用が終わるなら、ずらす(StripeTrialExtensionJob)
  def extend_stripe_trial(organization, subscription)
    return unless organization.personal? && organization.trial_extended? && organization.in_trial?
    return unless subscription.status == "trialing" && subscription[:trial_end].to_i < organization.trial_ends_at.to_i

    StripeTrialExtensionJob.perform_later(organization)
  end

  # 法人プランは契約を手で管理しているので、個人プランの人にだけ送る
  def notify(organization, change)
    return unless organization.personal?

    organization.users.admin.find_each do |user|
      mail = if change == :scheduled
        BillingMailer.cancel_scheduled(user, organization.cancel_effective_at)
      else
        BillingMailer.cancel_reverted(user, organization.current_period_end)
      end
      mail.deliver_later
    end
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
