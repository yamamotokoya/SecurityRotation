# メールアドレスの確認。確認のリンク(show)はログインしていなくても開ける。
# 再送(create)はログイン中の本人だけ。
class EmailVerificationsController < ApplicationController
  allow_unauthenticated_access only: :show
  rate_limit to: 5, within: 10.minutes, only: :create,
    with: -> { redirect_back fallback_location: root_path, alert: "再送の回数が多すぎます。しばらくしてから再度お試しください。" }

  def show
    user = User.find_by_token_for(:email_verification, params[:token])
    if user
      user.update!(email_verified_at: Time.current) unless user.email_verified?
      redirect_to(authenticated? ? root_path : new_session_path, notice: "メールアドレスを確認しました。")
    else
      redirect_to(authenticated? ? root_path : new_session_path, alert: "確認のリンクが古いか、正しくありません。ログインして、確認のメールを送り直してください。")
    end
  end

  def create
    UserMailer.email_verification(Current.user).deliver_later unless Current.user.email_verified?
    redirect_back fallback_location: root_path, notice: "確認のメールを #{Current.user.email_address} に送りました。"
  end

  private

  def allowed_without_site? = true
end
