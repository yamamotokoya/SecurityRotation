module DemosHelper
  # 見本が消える時刻(「15:40」、日をまたぐなら「明日の1:30」)
  def demo_expires_label(organization)
    at = organization.demo_expires_at.in_time_zone
    at.to_date == Date.current ? at.strftime("%-H:%M") : "明日の#{at.strftime('%-H:%M')}"
  end

  def demo_guide
    @demo_guide ||= DemoGuide.new
  end

  # 見本の帯・手順のボタン。個人の申し込みを受け付けているあいだは「この続きから使う」(DemoSwitch の先頭)で
  # 切り替えの画面へ。閉じているあいだは、見本を消して法人の申し込みへ
  def demo_signup_label
    signup_enabled? ? "この続きから使う（#{Organization.trial_label}無料）" : "法人プランの申し込み"
  end

  def demo_signup_button(css_class, form_class)
    if signup_enabled?
      button_to demo_signup_label, new_demo_switch_path, method: :get, class: css_class, form_class:
    else
      button_to demo_signup_label, demo_path, method: :delete, params: { next: "signup" }, class: css_class, form_class:
    end
  end
end
