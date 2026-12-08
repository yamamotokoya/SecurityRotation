require "test_helper"

# 見本(DemoSite の先頭)が、数字の画面の申し込みの数・試用の案内メール・メールの送信に混ざらないこと。
# 見本の段(Funnel#demo_steps)の数え方
class DemoCountingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    Current.reset
    @range = (Date.current - 29)..Date.current
  end

  test "見本の会社は、個人プランの申し込み・お試し中の数に入らない" do
    DemoSite.create!
    funnel = Funnel.new(@range)
    assert_equal 0, funnel.personal_steps.find { |step| step.key == :signups }.count
    assert_equal 0, funnel.current_in_trial
  end

  test "見本の段: 始めた → 時間割を作った → 切り替えの画面を開いた → 続きから試用を始めた。見本を終えてからの申し込みは別に数える" do
    3.times { DemoSite.count!("demo") }
    DemoSite.count!("demo_schedule")
    2.times { DemoSite.count!("demo_switch_page") }
    DailyPageVisit.create!(date: Date.current, page: "signup", utm_source: "demo", visitors: 1, views: 1)
    DailyPageVisit.create!(date: Date.current, page: "signup", utm_source: "", visitors: 5, views: 5)
    from_demo = Organization.start_personal_trial(name: "見本から")
    from_demo.signup_source = "demo"
    from_demo.save!
    switched = Organization.start_personal_trial(name: "切り替えた")
    switched.signup_source = DemoSwitch::SOURCE
    switched.save!
    Organization.start_personal_trial(name: "ふつうに").save!

    funnel = Funnel.new(@range)
    steps = funnel.demo_steps
    assert_equal %i[demo demo_schedule demo_switch_page demo_switches], steps.map(&:key)
    assert_equal [ 3, 1, 2, 1 ], steps.map(&:count)
    assert_equal [ nil, 33, 200, 50 ], steps.map(&:rate)
    assert_equal 1, funnel.demo_restart_signup_page_visitors
    assert_equal 1, funnel.demo_restart_signups
  end

  test "試用の案内メールは、見本の会社には送らない" do
    user = DemoSite.create!(now: 2.days.ago)
    # 試用の案内の条件(試用の終わる日)を無理に付けても、見本の人は案内を止めてある
    assert user.trial_mails_stopped?
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { SendTrialMailsJob.perform_now }
    assert_empty ActionMailer::Base.deliveries
  end

  test "見本のアドレス(@demo.invalid)あてのメールは捨て、ほかのあて先にだけ送る" do
    user = DemoSite.create!
    ActionMailer::Base.deliveries.clear
    UserMailer.email_verification(user).deliver_now
    assert_empty ActionMailer::Base.deliveries

    mail = Mail.new(from: "a@example.com", to: [ user.email_address, "real@example.com" ], subject: "x", body: "y")
    DemoMailInterceptor.delivering_email(mail)
    assert_equal [ "real@example.com" ], mail.to
    assert mail.perform_deliveries
  end
end
