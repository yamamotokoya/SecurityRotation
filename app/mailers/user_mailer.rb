class UserMailer < ApplicationMailer
  def email_verification(user)
    @user = user
    @url = verify_email_url(user.generate_token_for(:email_verification))
    mail to: user.email_address, subject: "【ローテポン】メールアドレスの確認"
  end

  def password_reset(user)
    @user = user
    @url = edit_password_url(user.password_reset_token)
    mail to: user.email_address, subject: "【ローテポン】パスワードの再設定"
  end
end
