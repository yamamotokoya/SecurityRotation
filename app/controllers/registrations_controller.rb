# 個人での申し込み(/signup)。会社・現場・管理者を作ってそのままログインし、
# 確認のメールを送る。本番ではキーの準備ができるまで閉じておく(signup_enabled?)。
class RegistrationsController < ApplicationController
  allow_unauthenticated_access
  before_action :require_signup_enabled
  before_action -> { redirect_to root_path if authenticated? }
  include PageVisitCounting
  count_page_visit :signup, only: :new
  rate_limit to: 10, within: 1.hour, only: :create,
    with: -> { redirect_to signup_path, alert: "申し込みの回数が多すぎます。しばらくしてから再度お試しください。" }

  def new
    @signup = Signup.new(source: ("demo" if params[:from] == "demo"))
  end

  def create
    @signup = Signup.new(signup_params)
    # ボットには成功したように見せて、何も作らない
    return redirect_to new_session_path if @signup.bot?

    if @signup.save
      start_new_session_for @signup.user
      UserMailer.email_verification(@signup.user).deliver_later
      redirect_to rotation_path(anchor: "onboarding"),
        notice: "登録しました。#{Organization.trial_label}（#{helpers.japanese_date_label(@signup.user.organization.trial_ends_at.to_date)}まで）は、" \
                "法人プランと同じく、すべての機能を無料で使えます。確認のメールを送ったので、リンクを開いてください。"
    else
      render :new, status: :unprocessable_content
    end
  end

  private

  def signup_params
    params.expect(signup: %i[email_address password site_name terms_agreed website source])
  end

  def require_signup_enabled
    head :not_found unless signup_enabled?
  end

  def allowed_without_site? = true
end
