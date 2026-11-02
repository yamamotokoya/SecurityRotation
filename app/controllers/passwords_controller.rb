# パスワードの再設定(Rails 8 の標準の形)。メールアドレスを入れると再設定のリンクを送る。
# 登録の有無が分からないよう、どのアドレスでも同じ案内を出す。
class PasswordsController < ApplicationController
  allow_unauthenticated_access
  before_action :set_user_by_token, only: %i[edit update]
  rate_limit to: 10, within: 3.minutes, only: :create,
    with: -> { redirect_to new_password_path, alert: "回数が多すぎます。しばらくしてから再度お試しください。" }

  def new
  end

  def create
    if (user = User.find_by(email_address: params[:email_address].to_s.strip.downcase))
      UserMailer.password_reset(user).deliver_later
    end
    redirect_to new_session_path, notice: "登録されているアドレスなら、パスワードを設定し直すためのメールを送りました。15分以内に開いてください。"
  end

  def edit
  end

  def update
    if params[:password].to_s.length < 8
      return redirect_to edit_password_path(params[:token]), alert: "パスワードは8文字以上にしてください。"
    end

    if @user.update(params.permit(:password, :password_confirmation))
      @user.sessions.destroy_all
      redirect_to new_session_path, notice: "パスワードを設定し直しました。新しいパスワードでログインしてください。"
    else
      redirect_to edit_password_path(params[:token]), alert: "2回の入力が一致しませんでした。"
    end
  end

  private

  def set_user_by_token
    @user = User.find_by_password_reset_token!(params[:token])
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    redirect_to new_password_path, alert: "リンクが古いか、正しくありません。もう一度メールを送ってください。"
  end

  def allowed_without_site? = true
end
