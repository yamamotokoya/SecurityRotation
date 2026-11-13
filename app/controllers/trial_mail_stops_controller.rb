# 試用中の案内メールを止める(決まりは TrialMailDelivery の先頭)。
# メールの「この案内メールを止める」のリンクから、ログインせずに開く。リンクの署名つきトークンで本人を確かめ、
# 改ざん・別の用途のトークンでは開けない。開くと確認の画面(show)、ボタンを押すと止める(create)。
# 止めるのは試用の案内メールだけ。パスワード・お支払いなどのメールは止めない
class TrialMailStopsController < ApplicationController
  allow_unauthenticated_access
  before_action :set_user

  def show
  end

  def create
    @user.update!(trial_mails_stopped_at: Time.current) unless @user.trial_mails_stopped?
    redirect_to trial_mail_stop_path(params[:token]), notice: "試用の案内メールを止めました。"
  end

  private

  def set_user
    @user = User.find_by_token_for(:trial_mail_stop, params[:token].to_s)
    render :invalid, status: :not_found unless @user
  end

  def allowed_without_site? = true
end
