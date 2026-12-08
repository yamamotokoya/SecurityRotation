# 法人プランの申し込み(/apply)。ログインしなくても開ける(あとで紹介ページからもつなぐ)。
# 最初に「まず無料で試す(personal)」か法人かを選んでもらい、試すならその場で申し込める画面(/signup)へ案内する
# (2026-12-08 に個人プランの月額の新規受付を終えたので、/billing のカード登録へは案内しない)。
# 法人は受付記録を残し(来た元も。FirstTouch の先頭)、運営者と申し込んだ人にメールを送る。請求書の送付と切り替えは運営者が手動で行う
class CorporateApplicationsController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  count_page_visit :apply, only: :new
  rate_limit to: 5, within: 1.hour, only: :create,
    with: -> { redirect_to apply_path, alert: "申し込みの回数が多すぎます。しばらくしてから再度お試しください。" }

  def new
    @applicant_type = params[:type].presence_in(%w[personal corporate])
    @application = CorporateApplication.new(billing_cycle: "monthly", payment_method: "invoice", **prefill_from_account)
  end

  def create
    # JavaScript が動かずに「個人」を選んで送られたときは、個人の案内を出す
    return redirect_to apply_path(type: "personal") if params[:applicant_type] == "personal"

    @applicant_type = "corporate"
    @application = CorporateApplication.new(application_params)
    @application.assign_attributes(first_touch_attributes)
    # ボットには成功したように見せて、何も残さない
    if @application.bot?
      Rails.logger.info("[法人プランの申し込み] 見えない入力欄に入力があったので捨てました ip=#{request.remote_ip}")
      return redirect_to apply_thanks_path
    end

    if @application.save
      CorporateApplicationMailer.notify_operator(@application).deliver_later
      CorporateApplicationMailer.received(@application).deliver_later
      redirect_to apply_thanks_path
    else
      render :new, status: :unprocessable_content
    end
  end

  def thanks; end

  private

  def application_params
    params.expect(corporate_application: %i[company_name office_name contact_name email_address phone billing_cycle
                                            payment_method industry daily_attendance current_account_email message hp_check])
  end

  # 来た元(FirstTouch の先頭)。Cookie が無ければ、ログインしている会社の値
  def first_touch_attributes
    # ログイン中は、自分の会社に残っている来た元を先に使う(事務所の共用のパソコンでは、cookie が別の人のものでありうる)
    if authenticated?
      own = Current.user.organization.slice(:first_touch_source, :first_touch_page, :first_touch_content).symbolize_keys
      return own if own[:first_touch_source].present?
    end
    FirstTouch.attributes(cookies)
  end

  # 自分で申し込んだ会社(personal。お試し・無料・支払い中)でログイン中の人が開いたら、メールアドレスを入れておく
  def prefill_from_account
    return {} unless authenticated?

    attrs = { email_address: Current.user.email_address }
    attrs[:current_account_email] = Current.user.email_address if Current.user.organization.personal?
    attrs
  end

  def allowed_without_site? = true
end
