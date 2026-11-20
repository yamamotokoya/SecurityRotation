# アンケートに答えて試用を延ばした会社(Organization#extend_trial!)の、Stripe の試用の終わりをずらす。
# 試用中にカードを登録した会社は、Stripe の定期支払いに「試用の終わり(trial_end)」が入っている
# (BillingController#checkout_params)。ずらさないと、延ばした試用のあいだに請求されてしまう。
# 積むのは、アンケートに答えて延ばしたとき(FeedbacksController)と、延ばしたあとに定期支払いが結び付いたとき
# (StripeSubscriptionSync。支払いの画面を開いたまま延ばし、そのあと申し込みを済ませた場合)。
# - Stripe の状態が試用中(trialing)のときだけ、trial_end を会社の新しい試用の終わりにする(日割りなし)
# - すでに請求済み(active など)のときは触らない(払った1か月が延ばした試用の終わりより先まで続くので損はさせない。
#   ここで trial_end を入れると、払った期間を捨てて請求し直すことになる)
# - すでに同じか後の日時になっていれば何もしない(何回動いても同じ結果)
# - 失敗したら MAX_ATTEMPTS 回までやり直す。間隔は5分・10分・20分…だが、延ばす前の試用の終わり
#   (Organization#original_trial_ends_at。Stripe が請求を始める時刻)までの残りが短いときは、残りの4分の1まで縮める
#   (最短 MIN_WAIT)。それでもだめなら運営者にメールで知らせる(運営者が Stripe で直す)。
#   延ばす前の試用の終わりを過ぎていれば、件名に「請求済みの可能性」を出す
# 状態の書き戻しは、Stripe から届く customer.subscription.updated の Webhook(StripeSubscriptionSync)で行う
class StripeTrialExtensionJob < ApplicationJob
  queue_as :default

  MAX_ATTEMPTS = 5
  MIN_WAIT = 1.minute

  discard_on ActiveJob::DeserializationError

  def perform(organization, attempt = 1)
    return if organization.stripe_subscription_id.blank? || !organization.in_trial?

    subscription = Stripe::Subscription.retrieve(organization.stripe_subscription_id)
    return unless subscription.status == "trialing"

    new_end = organization.trial_ends_at.to_i
    return if subscription[:trial_end].to_i >= new_end

    Stripe::Subscription.update(organization.stripe_subscription_id, { trial_end: new_end, proration_behavior: "none" })
  rescue StandardError => e
    if attempt >= MAX_ATTEMPTS
      charged = self.class.charge_possible?(organization)
      OperatorMailer.stripe_trial_extension_failed(organization, e.message, charged:).deliver_later
    else
      self.class.set(wait: self.class.retry_wait(organization, attempt)).perform_later(organization, attempt + 1)
    end
  end

  # attempt 回目に失敗したあと、次にやり直すまでの間隔
  def self.retry_wait(organization, attempt, now: Time.current)
    wait = (5 * 2**(attempt - 1)).minutes
    original_end = organization.original_trial_ends_at
    return wait if original_end.nil?

    left = original_end - now
    return MIN_WAIT if left <= 0

    [ [ wait, (left / 4).seconds ].min, MIN_WAIT ].max
  end

  # 延ばす前の試用の終わりを過ぎた(Stripe が最初の請求をしたかもしれない)
  def self.charge_possible?(organization, now: Time.current)
    original_end = organization.original_trial_ends_at
    original_end.present? && now >= original_end
  end
end
