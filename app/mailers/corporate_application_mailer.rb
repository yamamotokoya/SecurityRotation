# 法人プランの申し込みを、運営者に知らせ、申し込んだ人には受け付けたことを知らせる
class CorporateApplicationMailer < ApplicationMailer
  # 申し込みの知らせを受け取る運営者のアドレス
  OPERATOR_EMAIL = ENV.fetch("OPERATOR_EMAIL", "koyayamamoto0@gmail.com")

  def notify_operator(application)
    @application = application
    @organization = application.current_organization
    mail to: OPERATOR_EMAIL, reply_to: application.email_address,
      subject: "【ローテポン】法人プランの申し込み: #{application.company_name} #{application.office_name}"
  end

  def received(application)
    @application = application
    # 送り元は返信を受けないアドレスなので、返信は問い合わせ先へ届くようにする
    mail to: application.email_address, reply_to: Rails.application.config.x.support_email,
      subject: "【ローテポン】法人プランのお申し込みを受け付けました"
  end
end
