# 支払いの画面(会社の管理者だけ)。カードの入力・変更・解約は Stripe の画面で行うので、
# カード番号はこのサーバーを通らない。
class BillingController < ApplicationController
  before_action :require_admin
  before_action :set_organization
  before_action :require_billing_configured, only: %i[checkout portal]

  def show
    @configured = Billing.configured?
  end

  # Stripe Checkout で個人プランの月額の支払いを登録する。お試しの残りがあれば、その日までは請求しない
  def checkout
    # 法人プランは請求書・手作業での契約なので、ここからは申し込まない
    return redirect_to billing_path, notice: "このプランではカードの登録は要りません。" if @organization.unlimited?
    return redirect_to billing_path, notice: "お支払いは登録済みです。" if @organization.paid?
    unless Current.user.email_verified?
      return redirect_to billing_path, alert: "先にメールアドレスの確認を済ませてください（画面上部から確認のメールを送り直せます）。"
    end

    session = Stripe::Checkout::Session.create(checkout_params)
    redirect_to session.url, allow_other_host: true, status: :see_other
  end

  # Stripe のカスタマーポータル(カードの変更・領収書・解約)
  # 法人は開かない(契約・請求書・解約はメールで受ける。切り替えのときに止めた個人プランの定期支払いの
  # 解約を、Stripe の画面から取り消せないようにする。Organization の先頭)
  def portal
    return redirect_to billing_path, notice: "法人プランの契約・請求書・解約については、メールでご連絡ください。" if @organization.corporate?
    return redirect_to billing_path, alert: "まだお支払いが登録されていません。" if @organization.stripe_customer_id.blank?

    session = Stripe::BillingPortal::Session.create(customer: @organization.stripe_customer_id, return_url: billing_url)
    redirect_to session.url, allow_other_host: true, status: :see_other
  end

  private

  def set_organization
    @organization = Current.user.organization
  end

  def require_billing_configured
    redirect_to billing_path, alert: "お支払いの受け付けは準備中です。" unless Billing.configured?
  end

  def checkout_params
    subscription_data = { metadata: { organization_id: @organization.id } }
    # Stripe は無料期間の終わりを48時間以上先にしか指定できない(Organization::TRIAL_CHARGE_DEFER_MIN)
    if @organization.defers_first_charge?
      subscription_data[:trial_end] = @organization.trial_ends_at.to_i
    end

    params = {
      mode: "subscription",
      line_items: [ { price: Billing.price_id, quantity: 1 } ],
      client_reference_id: @organization.id,
      subscription_data:,
      locale: "ja",
      success_url: billing_url(checkout: "success"),
      cancel_url: billing_url
    }
    if @organization.stripe_customer_id.present?
      params[:customer] = @organization.stripe_customer_id
    else
      params[:customer_email] = Current.user.email_address
    end
    params
  end

  def allowed_without_site? = true
end
