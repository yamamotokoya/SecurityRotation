# お支払い(個人プランの月額)の手続きを、会社の管理者に知らせる
class BillingMailer < ApplicationMailer
  # Stripe の画面で「期間の終わりに解約」したとき
  def cancel_scheduled(user, ends_at)
    @user = user
    @ends_at = ends_at
    mail to: user.email_address, subject: "【ローテポン】解約を受け付けました"
  end

  # 解約の予定を取り消したとき
  def cancel_reverted(user, next_payment_at)
    @user = user
    @next_payment_at = next_payment_at
    mail to: user.email_address, subject: "【ローテポン】解約を取り消しました"
  end
end
