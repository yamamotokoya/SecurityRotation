module DemosHelper
  # 見本が消える時刻(「15:40」、日をまたぐなら「明日の1:30」)
  def demo_expires_label(organization)
    at = organization.demo_expires_at.in_time_zone
    at.to_date == Date.current ? at.strftime("%-H:%M") : "明日の#{at.strftime('%-H:%M')}"
  end

  def demo_guide
    @demo_guide ||= DemoGuide.new
  end

  # 見本の帯・手順の「申し込む」。個人の申し込みが閉じているあいだは法人の申し込みへ
  def demo_signup_label
    signup_enabled? ? "申し込む（#{Organization::TRIAL_DAYS}日無料）" : "法人プランの申し込み"
  end
end
