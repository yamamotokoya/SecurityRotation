class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "ログインの試行回数が多すぎます。しばらくしてから再度お試しください。" }

  def new
  end

  def create
    if user = User.authenticate_by(params.permit(:email_address, :password))
      # 試用のあとに使えなくなったアカウント(お試し中に足した人。Organization の先頭)はログインさせない
      return redirect_to new_session_path, alert: Authentication::PLAN_LOCKED_MESSAGE unless user.login_allowed?

      start_new_session_for user
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "メールアドレスまたはパスワードが正しくありません。"
    end
  end

  # 見本(DemoSite の先頭)からログアウトしたときは、見本の会社もその場で消して紹介ページへ
  def destroy
    if demo_organization
      end_demo!
      return redirect_to landing_path, status: :see_other
    end

    terminate_session
    session.delete(:site_id)
    redirect_to new_session_path, status: :see_other
  end

  private

  # 担当の現場が無い人もログアウトはできるようにする
  def allowed_without_site? = true
end
