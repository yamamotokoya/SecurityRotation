class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "ログインの試行回数が多すぎます。しばらくしてから再度お試しください。" }

  def new
  end

  def create
    if user = User.authenticate_by(params.permit(:email_address, :password))
      start_new_session_for user
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "メールアドレスまたはパスワードが正しくありません。"
    end
  end

  def destroy
    terminate_session
    session.delete(:site_id)
    redirect_to new_session_path, status: :see_other
  end

  private

  # 担当の現場が無い人もログアウトはできるようにする
  def allowed_without_site? = true
end
