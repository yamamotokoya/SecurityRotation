require "test_helper"

# 見本の続きから自分の試用に切り替える(DemoSwitch・DemoSite の先頭)
class DemoSwitchesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1".freeze

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def start_demo
    post demo_url, headers: { "User-Agent" => BROWSER }
    Organization.demos.order(:id).last
  end

  def switch_params(**overrides)
    { email_address: "switch@example.com", password: "password123", terms_agreed: "1", website: "",
      site_name: "北口ビル", start_time: "09:00", end_time: "18:00", clear_staff: "1" }.merge(overrides)
  end

  def switch!(**overrides)
    post demo_switch_url, params: { demo_switch: switch_params(**overrides) }
  end

  def counts_for(org)
    site_ids = Site.where(organization_id: org.id).pluck(:id)
    group_ids = RotationGroup.unscoped.where(site_id: site_ids).pluck(:id)
    {
      staffs: Staff.unscoped.where(organization_id: org.id).count,
      work_histories: WorkHistory.unscoped.where(site_id: site_ids).count,
      slots: ScheduleSlot.unscoped.where(rotation_group_id: group_ids).count,
      work_days: WorkDay.unscoped.where(site_id: site_ids).count,
      ng_pairs: NgPair.unscoped.where(site_id: site_ids).count,
      day_notes: DayNote.unscoped.where(site_id: site_ids).count,
      posts: Post.unscoped.where(site_id: site_ids).count,
      groups: group_ids.size,
      qualifications: Qualification.unscoped.where(organization_id: org.id).count,
      activations: PostActivation.unscoped.where(post_id: Post.unscoped.where(site_id: site_ids).select(:id)).count
    }
  end

  # 共有リンクとその日のメモを作っておく(消す/残すの確かめ用)
  def add_share_link_and_note(org)
    site = org.sites.first
    Current.set(site:) do
      WorkDay.for(Date.current).issue_share_token!
      DayNote.create!(work_date: Date.current, body: "見本のメモ")
    end
  end

  test "帯の「この続きから使う」から切り替えの画面を開ける。見本の現場の値が初期値で、開いた数は見本ごとに1回" do
    org = start_demo
    get rotation_url
    assert_select ".demo-band form[action=?][method=get] button", new_demo_switch_path, text: /この続きから使う/

    assert_difference -> { DailyPageVisit.where(page: "demo_switch_page").sum(:visitors) } => 1 do
      get new_demo_switch_url
      get new_demo_switch_url
    end
    assert_response :success
    assert_select "input[name=?][value=?]", "demo_switch[site_name]", DemoSite::SITE_NAME
    assert_select "input[name=?][value=?]", "demo_switch[start_time]", "08:00"
    assert_select "input[name=?][value=?]", "demo_switch[end_time]", "17:00"
    assert_select "input[type=checkbox][name=?][checked]", "demo_switch[clear_staff]"
    assert_select ".demo-switch .honeypot input[name=?]", "demo_switch[website]"
    # この画面では帯のボタン・見本の手順を出さない。オレンジは1つ
    assert_select ".demo-band", 1
    assert_select ".demo-band button", 0
    assert_select ".demo-guide", 0
    assert_select ".btn-primary", 1
    assert org.reload.demo?
  end

  test "切り替えると、見本の会社がそのまま試用中の個人の会社になる(スタッフと出勤の記録を消す)" do
    org = start_demo
    add_share_link_and_note(org)
    user = org.users.sole
    old_session_ids = user.sessions.pluck(:id)
    before = counts_for(org)

    assert_enqueued_emails 1 do
      assert_no_difference -> { Organization.count } do
        switch!
      end
    end
    assert_redirected_to rotation_url
    org.reload
    user.reload

    assert_not org.demo?
    assert org.personal?
    assert org.in_trial?
    assert_equal "北口ビル", org.name
    assert_equal DemoSwitch::SOURCE, org.signup_source
    assert_equal Date.current, org.trial_started_at.to_date
    assert_equal Organization.trial_end_for(Date.current, Organization::TRIAL_DAYS), org.trial_ends_at
    assert_in_delta Time.current, org.created_at, 5.seconds

    site = org.sites.sole
    assert_equal "北口ビル", site.name
    assert_equal "09:00", site.start_time.strftime("%H:%M")
    assert_equal "18:00", site.end_time.strftime("%H:%M")

    assert_equal "switch@example.com", user.email_address
    assert user.authenticate("password123")
    assert_nil user.email_verified_at
    assert_nil user.onboarding_dismissed_at
    assert_nil user.trial_mails_stopped_at

    after = counts_for(org)
    %i[staffs work_histories slots work_days ng_pairs day_notes].each { |key| assert_equal 0, after[key], key }
    %i[posts groups qualifications activations].each { |key| assert_equal before[key], after[key], key }

    # 見本のログインは消え、ふつうのログイン(ずっと残る cookie)になる
    assert_empty Session.where(id: old_session_ids)
    assert_equal 1, user.sessions.count
    set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
    expires = set_cookie[/session_id=[^\n]*expires=([^;\n]+)/i, 1]
    assert expires, "ログインの cookie を出し直す"
    assert Time.httpdate(expires) > 1.year.from_now, "見本の期限で切れる cookie のままにしない"

    follow_redirect!
    assert_response :success
    assert_select ".demo-band", 0
    assert_match "見本の続きから", flash[:notice].to_s + response.body
  end

  test "チェックを外すと、見本の内容を全部残す" do
    org = start_demo
    add_share_link_and_note(org)
    before = counts_for(org)
    switch!(clear_staff: "0")
    assert_redirected_to rotation_url
    assert_not org.reload.demo?
    assert_equal before, counts_for(org)
    assert_equal 15, before[:staffs]
  end

  test "切り替えたあとは、見本の制限(使える画面・作れる数)が外れる" do
    org = start_demo
    get organization_url
    assert_redirected_to rotation_url

    switch!
    get organization_url
    assert_response :success
    get billing_url
    assert_response :success

    site = Site.find(org.sites.first.id)
    Current.set(site:) do
      (DemoSite::STAFFS.size + 30).times { |i| Staff.create!(name: "本物#{i}") }
      assert_operator Staff.count, :>, 40
    end
  end

  test "期限を過ぎた見本は切り替えず、申し込みの画面へ案内する" do
    org = start_demo
    # cookie が切れた(ブラウザが送らない)ときは、ログインしていない人と同じく申し込みの画面へ(期限の知らせは出さない)
    travel_to org.demo_expires_at + 1.minute do
      switch!
      assert_redirected_to signup_url(utm_source: "demo", from: "demo")
      assert_nil flash[:alert]
    end
    assert org.reload.demo?
    assert_nil User.find_by(email_address: "switch@example.com")

    # cookie はまだあるが期限を過ぎた見本のログインと分かるときは、そのことを知らせる
    org.update_columns(demo_expires_at: 1.minute.ago)
    switch!
    assert_redirected_to signup_url(utm_source: "demo", from: "demo")
    assert_match "見本の時間", flash[:alert]
    assert_nil User.find_by(email_address: "switch@example.com")
  end

  test "確かめたあとに、ジョブが見本を消していたら、500 にせず申し込みの画面へ" do
    org = start_demo
    real_new = DemoSwitch.method(:new)
    destroyed_before_save = lambda do |*args, **kwargs|
      real_new.call(*args, **kwargs).tap { DemoSite.destroy!(Organization.find(org.id)) }
    end
    DemoSwitch.stub(:new, destroyed_before_save) { switch! }
    assert_redirected_to signup_url(utm_source: "demo", from: "demo")
    assert_match "見本の時間", flash[:alert]
    assert_not Organization.exists?(org.id)
    assert_nil User.find_by(email_address: "switch@example.com")
    get rotation_url
    assert_redirected_to new_session_url
  end

  test "見本のアドレス(@demo.invalid)では切り替えられない" do
    org = start_demo
    switch!(email_address: "someone@demo.invalid")
    assert_response :unprocessable_content
    assert_match "メールアドレスは使えません", response.body
    assert org.reload.demo?
  end

  test "スタッフの人数は、見本で登録した人も含めた実際の数を出す" do
    org = start_demo
    Current.set(site: Site.find(org.sites.first.id)) { Staff.create!(name: "貼り付けた人") }
    get new_demo_switch_url
    assert_select "label", text: /見本で登録したスタッフも含め、すべてのスタッフと出勤の記録を消す/
    assert_select ".form-help", text: /今のスタッフは#{DemoSite::STAFFS.size + 1}人です/
    switch!
    assert_equal 0, Staff.unscoped.where(organization_id: org.id).count
  end

  test "切り替えの途中で期限が来たら切り替えず、見本を終えて申し込みの画面へ" do
    org = start_demo
    real_new = DemoSwitch.method(:new)
    at_expiry = lambda do |*args, **kwargs|
      real_new.call(*args, **kwargs).tap do |switch|
        switch.define_singleton_method(:save) { |now: nil| super(now: user.organization.demo_expires_at) }
      end
    end
    DemoSwitch.stub(:new, at_expiry) { switch! }
    assert_redirected_to signup_url(utm_source: "demo", from: "demo")
    assert_not Organization.exists?(org.id)
    assert_nil User.find_by(email_address: "switch@example.com")
  end

  test "二重送信: 2回目は何もしない(2回目の値に変わらない)" do
    org = start_demo
    user = org.users.sole
    first = DemoSwitch.new(**switch_params, user:)
    second = DemoSwitch.new(**switch_params(email_address: "second@example.com", site_name: "別の名前"), user: User.find(user.id))
    assert first.save
    assert_not second.save
    assert second.already_switched?
    assert_equal "switch@example.com", user.reload.email_address
    assert_equal "北口ビル", org.reload.name

    # 画面から送り直しても、もう見本ではないので配置の画面へ戻すだけ
    sign_in_as user, site: org.sites.first
    switch!(email_address: "third@example.com")
    assert_redirected_to rotation_url
    assert_equal "switch@example.com", user.reload.email_address
  end

  test "期限ちょうどの見本は切り替えない(モデル)" do
    org = start_demo
    switch = DemoSwitch.new(**switch_params, user: org.users.sole)
    assert_not switch.save(now: org.demo_expires_at)
    assert switch.expired?
    assert org.reload.demo?
  end

  test "見本を消すジョブが先に読み込んだ会社でも、切り替えたあとは消さない" do
    org = start_demo
    stale = Organization.find(org.id)
    switch!
    assert_not DemoSite.destroy!(stale)
    assert Organization.exists?(org.id)

    org.update_columns(updated_at: Time.current)
    travel_to 1.day.from_now do
      assert_equal 0, DemoSite.destroy_expired!(pause: 0)
    end
    assert Organization.exists?(org.id)
    assert_nil org.reload.demo_expires_at
  end

  test "ほかの見本・本物の会社のデータには触れない" do
    other_demo = DemoSite.create!.organization
    real = organizations(:one)
    other_before = counts_for(other_demo)
    real_staffs = Staff.unscoped.where(organization_id: real.id).count
    real_histories = WorkHistory.unscoped.where(site_id: real.sites.select(:id)).count

    start_demo
    switch!
    assert_equal other_before, counts_for(other_demo)
    assert other_demo.reload.demo?
    assert_equal real_staffs, Staff.unscoped.where(organization_id: real.id).count
    assert_equal real_histories, WorkHistory.unscoped.where(site_id: real.sites.select(:id)).count
  end

  test "見えない入力欄に何か入っていたら、何もせずに配置の画面へ戻す" do
    org = start_demo
    assert_no_enqueued_emails do
      switch!(website: "http://spam.example")
    end
    assert_redirected_to rotation_url
    assert org.reload.demo?
    assert_nil User.find_by(email_address: "switch@example.com")
  end

  test "入力が足りない・使われているアドレスなら、切り替えずに画面を出し直す" do
    org = start_demo
    switch!(terms_agreed: "0")
    assert_response :unprocessable_content
    assert_match "利用規約とプライバシーポリシーに同意してください", response.body

    switch!(email_address: users(:one).email_address)
    assert_response :unprocessable_content
    assert_match "すでに登録されています", response.body

    switch!(site_name: "", start_time: "25:00")
    assert_response :unprocessable_content
    assert_match "現場名を入れてください", response.body
    assert org.reload.demo?
  end

  test "同じ IP から何度も送ると止める" do
    start_demo
    DemoSwitchesController.cache_store.stub(:increment, 11) do
      switch!
    end
    assert_redirected_to new_demo_switch_url
    assert_match "回数が多すぎます", flash[:alert]
  end

  test "見本でない人・ログインしていない人は開けない" do
    get new_demo_switch_url
    assert_redirected_to signup_url(utm_source: "demo", from: "demo")

    sign_in_as users(:one)
    get new_demo_switch_url
    assert_redirected_to rotation_url
  end

  test "個人の申し込みが閉じているときは出さない(帯は法人の申し込みへ)" do
    start_demo
    Rails.env.stub(:production?, true) do
      ENV.delete("SIGNUP_ENABLED")
      get rotation_url
      assert_select ".demo-band form[action=?] button", demo_path, text: "法人プランの申し込み"
      assert_select "form[action=?]", new_demo_switch_path, 0
      get new_demo_switch_url
      assert_response :not_found
    end
  end

  test "数字の画面: 切り替えた会社は個人の申し込みの段に入れず、見本の段で別に数える。見本の過去の時間割は「使い始めた」に数えない" do
    org = start_demo
    get new_demo_switch_url
    switch!(clear_staff: "0")
    funnel = Funnel.new((Date.current - 6)..Date.current)
    assert_equal 1, funnel.demo_steps.find { |step| step.key == :demo_switch_page }.count
    assert_equal 1, funnel.demo_steps.find { |step| step.key == :demo_switches }.count
    assert_equal 0, funnel.personal_steps.find { |step| step.key == :signups }.count
    assert_equal 0, funnel.demo_switch_started
    assert_equal 0, funnel.demo_switch_paid

    # 切り替えたあとに時間割を作れば「使い始めた」に数える
    site = Site.find(org.sites.first.id)
    Current.set(site:) do
      group = RotationGroup.first
      staff = Staff.first
      ScheduleSlot.create!(rotation_group: group, staff:, work_date: Date.current, start_time: "08:00", end_time: "09:00", slot_type: :duty)
    end
    assert_equal 1, Funnel.new((Date.current - 6)..Date.current).demo_switch_started
  end

  test "スタッフを残して切り替えても、見本の時間割・出勤は、時間割を作ったか・試用中の最大人数に数えない" do
    org = start_demo
    switch!(clear_staff: "0")
    org.reload
    assert_not org.schedule_made?
    assert_equal 0, org.trial_max_attendance
  end

  test "個人の申し込みが閉じているときは、ログインしていなくても無い画面にする" do
    Rails.env.stub(:production?, true) do
      ENV.delete("SIGNUP_ENABLED")
      get new_demo_switch_url
      assert_response :not_found
      post demo_switch_url, params: { demo_switch: switch_params }
      assert_response :not_found
    end
  end
end
