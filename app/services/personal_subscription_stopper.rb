# 個人プランから法人プランに切り替えた会社の、個人プランのカードの定期支払い(Stripe)を止める。
# rake の organizations:corporate が、法人への切り替えを保存したあとに呼ぶ(lib/tasks/organizations.rake)。
#
# 止める対象(ほかのものには触らない):
# - その会社の Stripe の顧客(stripe_customer_id)の定期支払いと、会社に保存した定期支払い(stripe_subscription_id)のうち、
#   まだ続いているもの(STOPPABLE_STATUSES)で、明細がすべて個人プランの price(Billing.price_id)のものだけ。
#   終わったもの(FINISHED_STATUSES)は見ない
# - 「この会社のもの」(metadata の organization_id がこの会社か、id が保存した stripe_subscription_id)なのに、
#   明細に個人プランと別の price が混ざっているものは、止めずに「注意:」を出す
# - metadata が空で保存した id とも違い、個人プランの price でないもの(運営者が法人用に作ったものなど)は、
#   止めずに「そのままにしました」と出す
# - metadata の organization_id が別の会社を指しているものは止めない(個人プランの price なら「注意:」)
# - incomplete・paused など、止め方が決まっていない状態のもの(個人プランの price か、この会社のもの)は、
#   止めずに「注意:」を出す
# - すでに解約予定でも、解約の日(cancel_at)が今の期間の終わりより後なら、期間の終わりに解約するように直す
# - 個人プランの price が設定に無い(Billing.price_id が空)・Stripe の鍵が無いときは、見分けられないので何も止めず、注意を出す
#
# 止め方: 「期間の終わりに解約」(cancel_at_period_end)。すぐには解約しない。
# - 次の更新の請求が出ないので、法人の料金と二重に請求しない。払い済みの月の分の日割りの返金はしない(利用規約 第2条)
#   (すぐに解約しても返金はしないので、お客さんの損は同じ。法人は個人プランでできることをすべて含む)
# - すぐに解約すると、Stripe はその顧客のほかの請求書(法人の請求書を同じ顧客に送っていたとき)の自動の支払いまで
#   止めることがあるので、それを避ける
# - お試し中(trialing)なら、お試しの終わりで解約になり、請求は出ない
# - 支払いの再試行中(past_due)の請求書は、Stripe がそのまま再試行する(使った期間の分)
#
# 止めたあとに届く Webhook(解約予定・解約)は StripeSubscriptionSync が写す。会社はもう法人なので、
# 解約予定のお知らせのメールは送らず(StripeSubscriptionSync#notify は個人プランだけ)、法人の上限なしは
# subscription_status に関係なく続く。
#
# 2回流しても大丈夫: 解約済み・解約予定のものは「すでに止まっている」と出すだけ。
# Stripe の呼び出しが失敗しても、例外を外に出さず、止まっていないものを lines に書く(法人への切り替えは済んだまま)
class PersonalSubscriptionStopper
  STOPPABLE_STATUSES = %w[active trialing past_due unpaid].freeze
  FINISHED_STATUSES = %w[canceled incomplete_expired].freeze

  Result = Struct.new(:lines, :failed, keyword_init: true) do
    def failed? = failed
  end

  def self.call(organization) = new(organization).call

  def initialize(organization)
    @organization = organization
    @lines = []
    @failed = false
  end

  def call
    if @organization.stripe_customer_id.blank? && @organization.stripe_subscription_id.blank?
      @lines << "個人プランのカードの登録はありません（止めるものはありません）。"
      return result
    end
    unless Billing.price_id.present? && Stripe.api_key.present?
      fail!("Stripe の鍵か個人プランの price（STRIPE_PRICE_ID）が設定に無いため、個人プランの定期支払いを見分けられず、何も止めていません。" \
            "Stripe のダッシュボードで、顧客 #{@organization.stripe_customer_id || '-'} の個人プランの定期支払いを解約してください。")
      return result
    end

    subscriptions = load_subscriptions
    return result if subscriptions.nil?

    stopped = subscriptions.count { |subscription| handle(subscription) }
    @lines << "止める個人プランの定期支払いはありませんでした。" if stopped.zero? && @lines.empty?
    result
  end

  private

  def result = Result.new(lines: @lines, failed: @failed)

  def fail!(message)
    @failed = true
    @lines << "注意: #{message}"
  end

  # 顧客の定期支払いすべてと、会社に保存した定期支払い(顧客が違っていても)。同じものは1つにする
  def load_subscriptions
    list = []
    if @organization.stripe_customer_id.present?
      list.concat(Stripe::Subscription.list(customer: @organization.stripe_customer_id, status: "all", limit: 100).data)
    end
    saved_id = @organization.stripe_subscription_id
    list << Stripe::Subscription.retrieve(saved_id) if saved_id.present? && list.none? { |subscription| subscription.id == saved_id }
    list
  rescue Stripe::StripeError => e
    fail!("Stripe から定期支払いを読めませんでした（#{e.class.name.demodulize}: #{e.message}）。個人プランの定期支払いは止まっていません。" \
          "Stripe のダッシュボードで、顧客 #{@organization.stripe_customer_id || '-'}・定期支払い #{@organization.stripe_subscription_id || '-'} を確かめて解約してください。" \
          "もう一度このタスクを流しても大丈夫です。")
    nil
  end

  # 止めたら true(すでに止まっている・対象外・注意を出したものは false)
  def handle(subscription)
    return false if FINISHED_STATUSES.include?(subscription.status)

    personal = personal_price?(subscription)
    owner = subscription.metadata&.[]("organization_id").to_s
    mine = owner == @organization.id.to_s || subscription.id == @organization.stripe_subscription_id
    other = owner.present? && !mine

    return skip_or_warn_other(subscription, personal, owner) if other
    unless personal || mine
      @lines << "そのままにしました: 定期支払い #{subscription.id}（個人プランの price ではないもの: #{price_ids(subscription).join(', ')}）。"
      return false
    end
    unless STOPPABLE_STATUSES.include?(subscription.status)
      fail!("#{subscription.status} の定期支払い #{subscription.id} があります。Stripe で確かめて解約してください。")
      return false
    end
    unless personal
      fail!("この会社の定期支払い #{subscription.id} に、個人プランと別の price（#{price_ids(subscription).join(', ')}）が混ざっているため、止めていません。" \
            "Stripe で確かめて、個人プランの分を解約してください。")
      return false
    end
    return false if already_scheduled?(subscription)

    Stripe::Subscription.update(subscription.id, cancel_at_period_end: true)
    @lines << "個人プランの定期支払い #{subscription.id} を、期間の終わりに解約するようにしました（次の更新の請求は出ません。日割りの返金はしません）。"
    true
  rescue Stripe::StripeError => e
    fail!("個人プランの定期支払い #{subscription.id} を止められませんでした（#{e.class.name.demodulize}: #{e.message}）。" \
          "Stripe のダッシュボードで解約してください。もう一度このタスクを流しても大丈夫です。")
    false
  end

  # 別の会社(metadata の organization_id)のもの。個人プランの price なら確かめてもらい、それ以外はそのまま
  def skip_or_warn_other(subscription, personal, owner)
    if personal
      fail!("定期支払い #{subscription.id} は別の会社（ID #{owner}）のものとして登録されているため、止めていません。確かめてください。")
    else
      @lines << "そのままにしました: 定期支払い #{subscription.id}（別の会社 ID #{owner} のもの）。"
    end
    false
  end

  # 期間の終わりまでに解約になる予定が、もう入っているか。cancel_at が今の期間の終わりより後なら、
  # その間に更新の請求が出るので、入っていないとみなす(期間の終わりが分からないときは、入っているとみなす)
  def already_scheduled?(subscription)
    scheduled = subscription[:cancel_at_period_end] == true || subscription[:cancel_at].present?
    return false unless scheduled

    period_end = period_end(subscription)
    if subscription[:cancel_at_period_end] != true && period_end && subscription[:cancel_at].to_i > period_end
      @lines << "定期支払い #{subscription.id} の解約の日が今の期間の終わりより後なので、期間の終わりに解約するように直します。"
      return false
    end

    @lines << "すでに解約予定です: 定期支払い #{subscription.id}。"
    true
  end

  # 今の期間の終わり(Unix 時刻)。API の版によって subscription 自体か、その明細(items)にある
  def period_end(subscription)
    subscription[:current_period_end] || Array(subscription.items&.data).map { |item| item[:current_period_end] }.compact.min
  end

  def price_ids(subscription)
    Array(subscription.items&.data).map { |item| item.price.is_a?(String) ? item.price : item.price&.id }
  end

  def personal_price?(subscription)
    ids = price_ids(subscription)
    ids.any? && ids.all? { |id| id == Billing.price_id }
  end
end
