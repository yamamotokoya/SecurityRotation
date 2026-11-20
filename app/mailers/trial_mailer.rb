# 個人プランの試用中に送る案内メール(6種類。1社に届くのは多くても6通)。いつ・誰に送るかの決まりは TrialMailDelivery の先頭。
# 金額・人数は Organization の定数から出す(文面に直書きしない)。
# どのメールにも「この案内メールを止める」のリンクを付け、案内を止めた人には送らない
class TrialMailer < ApplicationMailer
  WEEKDAYS = %w[日 月 火 水 木 金 土].freeze
  # 送信者の住所(特定電子メール法の表示)は config/application.rb の config.x.sender_address。
  # 空のあいだは、メールに住所の行を出さず、アンケート・試用の終わり・試用が終わったお知らせも送らない
  # (TrialMailDelivery::ADDRESS_REQUIRED_KINDS)
  def self.sender_address = Rails.application.config.x.sender_address.presence

  # 送信に失敗したら、間隔をあけてやり直す(TrialMailDeliveryJob の先頭)
  self.delivery_job = TrialMailDeliveryJob

  # 2日目: まだ時間割を作っていない会社に、最初の3手順
  def getting_started(user)
    return unless prepare(user)

    deliver_trial_mail "【ローテポン】最初の時間割は、3つの手順で作れます"
  end

  # 6日目: 便利な使い方を3つ(スタッフへの共有リンク・現場のルール・スタッフからの報告)
  def tips(user)
    return unless prepare(user)

    deliver_trial_mail "【ローテポン】スタッフへの共有リンクなど、便利な使い方を3つご紹介します"
  end

  # 10日目: アンケートに答えると試用が延びる案内
  def survey_invite(user)
    return unless prepare(user)

    deliver_trial_mail "【ローテポン】アンケートに答えると、試用が#{@extended_end_text}まで延びます"
  end

  # 13日目: アンケートの期限(試用の終わり)の前日の案内
  def survey_last_call(user)
    return unless prepare(user)

    deliver_trial_mail "【ローテポン】試用は#{@trial_end_text}までです（アンケートに答えると延びます）"
  end

  # 試用の終わりの数日前: 試用の残りと、試用のあとの扱い
  def trial_ending(user)
    return unless prepare(user)

    @days_left = [ (@trial_end_date - Date.current).to_i, 0 ].max
    # この日までに支払いを登録すれば、最初の請求が試用の終わりまで遅れる(BillingController と同じ境目)。
    # 期日を過ぎた回(最後の2日ほど)は、この一文を出さない
    last_date = @organization.charge_deferred_signup_last_date
    @charge_deferred_until = "#{last_date.month}月#{last_date.day}日（#{WEEKDAYS[last_date.wday]}）" if last_date && Date.current <= last_date
    subject = @days_left.zero? ? "【ローテポン】試用は今日で終わります" : "【ローテポン】試用は残り#{@days_left}日です（#{@trial_end_text}まで）"
    deliver_trial_mail subject
  end

  # 試用が終わった翌日から: 無料プランになったお知らせ
  def trial_ended(user)
    return unless prepare(user)

    deliver_trial_mail "【ローテポン】試用が終わり、無料プランになりました"
  end

  private

  # 案内を止めた人・試用の終わる日が無い会社には送らない(false を返すと mail を呼ばず、何も届かない)
  def prepare(user)
    return false if user.trial_mails_stopped? || user.organization.trial_ends_at.nil?

    @user = user
    @organization = user.organization
    @trial_end_date = @organization.trial_ends_at.to_date
    @trial_end_text = date_text(@trial_end_date)
    extended_end = @organization.extended_trial_ends_at
    @extended_end_text = date_text(extended_end.to_date) if extended_end
    @stop_url = trial_mail_stop_url(user.generate_token_for(:trial_mail_stop))
    true
  end

  def date_text(date) = "#{date.month}月#{date.day}日（#{WEEKDAYS[date.wday]}）"

  def deliver_trial_mail(subject)
    # メールソフトの「配信停止」からも、止める画面を開けるようにする
    headers["List-Unsubscribe"] = "<#{@stop_url}>"
    # 送り元は返信を受けないアドレスなので、返信は問い合わせ先へ届くようにする
    mail to: @user.email_address, reply_to: Rails.application.config.x.support_email, subject:
  end
end
