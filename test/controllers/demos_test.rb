require "test_helper"

# 登録なしで触れる見本を始める・使う・終える(DemoSite の先頭)
class DemosTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1".freeze

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def start_demo
    post demo_url, headers: { "User-Agent" => BROWSER }
  end

  def current_demo = Organization.demos.order(:id).last

  test "紹介ページのボタンから見本を始めると、ログインして配置の画面へ。帯と手順が出る" do
    # 消える時刻が日をまたがない時刻に止める(18時すぎに流すと「明日の1:33ごろ」になり、下の時刻の形に合わないため)
    travel_to Time.zone.now.change(hour: 9, min: 0)
    get landing_url
    assert_select "form[action=?][method=post] button", demo_path, text: /登録せずに見本を触ってみる/
    assert_select "form[action=?] .lp-btn-primary", demo_path, 0, "見本のボタンはオレンジにしない"

    assert_difference -> { Organization.demos.count } => 1, -> { DailyPageVisit.where(page: "demo").sum(:visitors) } => 1 do
      start_demo
    end
    assert_redirected_to rotation_url
    follow_redirect!
    assert_response :success
    assert_select ".demo-band", text: /これは見本です/
    # 紹介ページの「6時間で消えます」と食い違って見えないよう、時間と時刻を両方書く
    assert_select ".demo-band", text: /始めてから#{Organization::DEMO_HOURS}時間後（\d+:\d{2}ごろ）に消えます/
    assert_select ".demo-band form[action=?][method=get] button", new_demo_switch_path, text: "この続きから使う（#{Organization.trial_label}無料）"
    assert_select ".demo-guide-item", 3
    assert_select ".demo-guide-item.is-next", text: /出勤を選ぶ/
    # 見本で使えない画面はメニューに出さない。ログアウトの代わりに「見本を終える」
    assert_select ".navbar a", text: "お支払い", count: 0
    assert_select ".navbar a", text: "会社の設定", count: 0
    assert_select ".navbar a", text: "記録", count: 0
    assert_select ".navbar a", text: "トラブル報告", count: 0
    assert_select ".navbar button", text: "見本を終える"
    # 試用・無料プラン・メールの確認・はじめにやることの帯は出さない
    assert_select ".account-notice", 0
    assert_select "#onboarding", 0
    # オレンジは1画面に1つ(この画面は「配置から時間割まで作る」)
    assert_select ".btn-primary, .btn-submit-schedule", 1
  end

  test "出勤 → 自動配置 → 時間割 → 共有リンクまで通り、手順に印が付き、最後に申し込みの案内が出る" do
    start_demo
    org = current_demo
    site = org.sites.first
    off = Current.set(site:) { Staff.find_by!(name: DemoSite.first_off_staff_name) }

    post toggle_attendance_staff_url(off)
    assert_difference -> { DailyPageVisit.where(page: "demo_schedule").sum(:visitors) } => 1 do
      post daily_plan_rotation_url, params: { policy: "standard" }
    end
    assert_redirected_to board_rotation_groups_url
    get rotation_url
    assert_select ".demo-guide-item.is-done", 2

    # 配置を直して作り直しても、2回目は数えない
    assert_no_difference -> { DailyPageVisit.where(page: "demo_schedule").sum(:visitors) } do
      post generate_by_code_rotation_groups_url
    end

    post share_link_url
    get board_rotation_groups_url
    assert_response :success
    assert_select ".demo-guide-item.is-done", 3
    assert_select ".demo-guide-done form[action=?] button", new_demo_switch_path, text: /この続きから使う/
    assert_select ".demo-guide-done .btn-primary", 0, "最後の案内はオレンジにしない(画面のオレンジと重ねない)"

    token = WorkDay.unscoped.find_by!(site_id: site.id, date: Date.current).share_token
    assert_select "a[href=?]", shared_schedule_path(token)
    sign_out_cookie
    get shared_schedule_url(token)
    assert_response :success
    assert_select ".demo-shared-note", text: /見本/
    # 見本の共有リンクから報告は送れない
    get shared_report_url(token)
    assert_response :not_found
  end

  test "見本で使えない画面は、URL を直接開いても止める" do
    start_demo
    blocked = [
      [ :get, billing_url ], [ :post, checkout_billing_url ], [ :post, portal_billing_url ],
      [ :get, organization_url ], [ :patch, organization_url, { organization: { name: "変える" } } ],
      [ :post, organization_users_url, { user: { email_address: "x@example.com", password: "password123", role: "manager" } } ],
      [ :post, organization_sites_url, { site: { name: "2つ目" } } ],
      [ :post, email_verification_url ],
      [ :post, import_staffs_url ],
      [ :get, records_url ], [ :get, record_export_url ],
      [ :get, trouble_reports_url ], [ :get, new_trouble_report_url ],
      [ :get, staff_reports_url ], [ :patch, acceptance_staff_reports_url ],
      [ :get, edit_site_rule_url ], [ :post, feedbacks_url, { feedback: { body: "a" } } ],
      [ :post, load_sample_onboarding_url ], [ :delete, clear_sample_onboarding_url ],
      [ :get, funnel_url ]
    ]
    blocked.each do |verb, url, params|
      assert_no_emails do
        public_send(verb, url, params: params || {})
      end
      assert_redirected_to rotation_url, "#{verb} #{url}"
      assert_equal "見本では使えません。申し込むと使えます。", flash[:alert]
    end
    assert_equal 1, current_demo.users.count
    assert_equal 1, current_demo.sites.count
  end

  test "見本で使える画面は開ける" do
    start_demo
    [ rotation_url, board_rotation_groups_url, rotation_groups_url, staffs_url, posts_url, ng_pairs_url,
      help_url ].each do |url|
      get url
      assert_response :success, url
    end
    # エクセルからの貼り付けは使える
    post paste_confirm_staffs_url, params: { roster_text: "見本の追加 一郎" }
    assert_response :success
  end

  test "ほかの訪問者の見本は見えず、触れない" do
    start_demo
    first = current_demo
    first_site = first.sites.first
    first_staff = Current.set(site: first_site) { Staff.find_by!(name: DemoSite.first_off_staff_name) }
    first_post = Current.set(site: first_site) { Post.first }
    reset!
    start_demo
    assert_not_equal first.id, current_demo.id

    get staff_url(first_staff)
    assert_response :not_found
    post toggle_attendance_staff_url(first_staff)
    assert_response :not_found
    get edit_post_url(first_post)
    assert_response :not_found
    assert_not WorkHistory.unscoped.exists?(staff_id: first_staff.id, work_date: Date.current), "ほかの見本の出勤は変わらない"
    # 自分の見本の名簿は、自分の見本の15人だけ
    get staffs_url
    assert_select "a[href=?]", staff_path(first_staff), 0
  end

  test "期限を過ぎた見本を開くと、ログインを外して紹介ページへ戻す" do
    start_demo
    org = current_demo
    org.update!(demo_expires_at: 1.minute.ago)

    get rotation_url
    assert_redirected_to landing_url
    assert_not Session.exists?(user_id: org.users.first.id)
    follow_redirect!
    assert_select ".lp-notice", text: /見本の時間/
    assert_select ".demo-band", 0
  end

  test "ロボットには作らない" do
    assert_no_difference -> { Organization.count } do
      post demo_url, headers: { "User-Agent" => "Googlebot/2.1" }
      post demo_url, headers: { "User-Agent" => "" }
    end
    assert_redirected_to landing_url
  end

  test "古いブラウザ(iOS 16 の Safari)では見本を作らず、OS の更新の案内を出す" do
    old_safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"
    assert_no_difference -> { Organization.count } do
      post demo_url, headers: { "User-Agent" => old_safari }
    end
    assert_response :not_acceptable
    assert_includes response.body, "ソフトウェアアップデート"
    assert_includes response.body, "ブラウザで開く"
  end

  test "アドレスを直接開いた(GET)ときは紹介ページへ" do
    get "/demo"
    assert_redirected_to "/"
  end

  test "混み合っているとき(同時の数・直近の数)は作らずに知らせる" do
    DemoSite.stub(:available?, false) do
      assert_no_difference -> { Organization.count } do
        start_demo
      end
    end
    assert_redirected_to landing_url
    follow_redirect!
    assert_select ".lp-notice", text: /混み合っています/
  end

  test "同じ IP アドレスから作りすぎると止める" do
    DemosController.cache_store.stub(:increment, DemoSite::RATE_PER_IP + 1) do
      assert_no_difference -> { Organization.count } do
        start_demo
      end
    end
    assert_redirected_to landing_url
    assert_match "混み合っています", flash[:demo_notice]
  end

  test "ログイン中の人が押しても、新しく作らない" do
    sign_in_as users(:one)
    assert_no_difference -> { Organization.count } do
      start_demo
    end
    assert_redirected_to rotation_url
  end

  test "「見本を使わずに申し込む」で見本を消し、見本から来た印を付けて申し込みの画面へ。申し込むと来た元が残る" do
    start_demo
    org = current_demo
    delete demo_url, params: { next: "signup" }
    assert_redirected_to signup_url(utm_source: "demo", from: "demo")
    assert_not Organization.exists?(org.id)

    assert_difference -> { DailyPageVisit.where(page: "signup", utm_source: "demo").sum(:visitors) } => 1 do
      get signup_url(utm_source: "demo", from: "demo"), headers: { "User-Agent" => BROWSER }
      assert_response :success
    end
    assert_select "input[type=hidden][name=?][value=demo]", "signup[source]"

    post signup_url, params: { signup: { email_address: "from-demo@example.com", password: "password123",
                                         terms_agreed: "1", source: "demo" } }
    created = User.find_by!(email_address: "from-demo@example.com").organization
    assert_equal "demo", created.signup_source
    assert_not created.demo?
    assert created.in_trial?
  end

  test "「見本を終える」(ログアウト)でも見本を消して紹介ページへ" do
    start_demo
    org = current_demo
    delete session_url
    assert_redirected_to landing_url
    assert_not Organization.exists?(org.id)

    start_demo
    org = current_demo
    delete demo_url
    assert_redirected_to landing_url
    assert_not Organization.exists?(org.id)
  end

  test "見本では作れる数に上限がある(スタッフ40人)" do
    start_demo
    site = current_demo.sites.first
    Current.set(site:) { 25.times { |i| Staff.create!(name: "追加#{i}") } }
    post staffs_url, params: { staff: { name: "41人目" } }
    assert_response :unprocessable_content
    assert_match "見本ではスタッフは40人までです", response.body
  end

  test "期限を過ぎた見本の共有リンクは、消す前でも見つからない" do
    start_demo
    org = current_demo
    site = org.sites.first
    token = Current.set(site:) { WorkDay.for(Date.current).tap(&:issue_share_token!).share_token }
    get shared_schedule_url(token)
    assert_response :success
    org.update!(demo_expires_at: 1.minute.ago)
    get shared_schedule_url(token)
    assert_response :not_found
  end

  test "見えない入力欄に何か入っていたら作らない" do
    assert_no_difference -> { Organization.count } do
      post demo_url, params: { website: "http://spam.example" }, headers: { "User-Agent" => BROWSER }
    end
    assert_redirected_to landing_url
  end

  test "紹介ページの見本のボタンには、見えない入力欄が付いている" do
    get landing_url
    assert_select "form.lp-demo-form .lp-honeypot input[name=website]"
  end

  test "混み合いで断った回数を数える" do
    DemoSite.stub(:available?, false) do
      assert_difference -> { DailyPageVisit.where(page: "demo_busy").sum(:views) } => 1 do
        start_demo
      end
    end
    # 同じ IP からの回数の制限で断った分は、混み合いに数えない
    DemosController.cache_store.stub(:increment, DemoSite::RATE_PER_IP + 1) do
      assert_no_difference -> { DailyPageVisit.where(page: "demo_busy").sum(:views) } do
        start_demo
      end
    end
  end

  test "見本のまま、ログイン・メールの確認のリンク・パスワードの画面を開くと、見本を消してからその画面を出す" do
    [ -> { get new_session_url }, -> { get verify_email_url("bad-token") }, -> { get new_password_url },
      -> { post session_url, params: { email_address: users(:one).email_address, password: "password" } } ].each do |open_page|
      start_demo
      org = current_demo
      open_page.call
      assert_not Organization.exists?(org.id)
      assert_not_equal rotation_url, response.location if response.redirect?
      follow_redirect! if response.redirect?
      assert_select ".demo-band", 0
      reset!
    end
  end

  test "見本のまま申し込みの画面を開くと、見本を消さずに「この続きから使う」の画面へ回す" do
    start_demo
    org = current_demo
    get signup_url
    assert_redirected_to new_demo_switch_url
    assert Organization.exists?(org.id)
    assert current_demo.demo?
  end

  test "見本から来た印の付いた申し込みの画面は、見本を終えてから出す" do
    start_demo
    org = current_demo
    get signup_url(utm_source: "demo", from: "demo")
    assert_response :success
    assert_not Organization.exists?(org.id)
    assert_select "input[type=hidden][name=?][value=demo]", "signup[source]"
    assert_select ".demo-band", 0
  end

  test "見本のまま法人の申し込みの画面を開くと、見本を消さずに切り替えの画面へ。案内メールを止める画面は見本を終えてから出す" do
    start_demo
    org = current_demo
    get apply_url(type: "corporate")
    assert_redirected_to new_demo_switch_url
    assert current_demo&.demo?
    follow_redirect!
    assert_select ".demo-switch", text: /法人プランで申し込みたい方も/

    # 個人の申し込みが閉じているときは、今までどおり見本を終えてから法人の申し込みを出す
    Rails.env.stub(:production?, true) do
      ENV.delete("SIGNUP_ENABLED")
      get apply_url
    end
    assert_response :success
    assert_not Organization.exists?(org.id)
    assert_select ".demo-band", 0

    start_demo
    org = current_demo
    get trial_mail_stop_url("bad-token")
    assert_not Organization.exists?(org.id)
  end

  test "ログイン・パスワードの画面の先読みでは、見本を消さない" do
    start_demo
    org = current_demo
    [ { "Sec-Purpose" => "prefetch" }, { "X-Sec-Purpose" => "prefetch" }, { "Purpose" => "prefetch" } ].each do |headers|
      get new_session_url, headers: headers
      assert_response :no_content
      get new_password_url, headers: headers
      assert_response :no_content
    end
    assert Organization.exists?(org.id)
    get rotation_url
    assert_response :success
    assert_select "meta[name=turbo-prefetch][content=false]"
  end

  test "本物のアカウントでログイン中に、ログイン・パスワードの画面を開いてもログアウトされない" do
    sign_in_as users(:one)
    get new_session_url
    assert_response :success
    get new_password_url
    assert_response :success
    get rotation_url
    assert_response :success
    assert_select ".navbar button", text: "ログアウト"
    assert_select "meta[name=turbo-prefetch]", 0
  end

  test "見本では、今日の前後7日の外の日付を開けない" do
    start_demo
    patch work_date_url, params: { date: (Date.current + 7).iso8601 }
    get rotation_url
    assert_select ".work-date-current", text: /#{(Date.current + 7).month}月#{(Date.current + 7).day}日/
    patch work_date_url, params: { date: (Date.current + 8).iso8601 }
    get rotation_url
    assert_select ".work-date-current", text: /#{Date.current.month}月#{Date.current.day}日/
    assert_match "今日の前後7日まで", response.body
    patch work_date_url, params: { date: (Date.current - 30).iso8601 }
    post toggle_attendance_staff_url(Current.set(site: current_demo.sites.first) { Staff.find_by!(name: DemoSite.first_off_staff_name) })
    assert_not WorkHistory.unscoped.where(site_id: current_demo.sites.first.id, work_date: Date.current - 30).exists?
  end

  test "ログイン画面は見本を消したあと、ログインしていない画面として出す" do
    start_demo
    get new_session_url
    assert_response :success
    assert_select "form[action=?]", session_path
    assert_select ".navbar button", text: "見本を終える", count: 0
  end

  test "見本で使えない操作を JSON で呼ぶと 403" do
    start_demo
    get records_url, as: :json
    assert_response :forbidden
    patch acceptance_staff_reports_url, as: :json
    assert_response :forbidden
  end

  test "見本では、使えない画面へのボタン(CSV・写真・現場のルール・報告の受け付け・記録)を出さない" do
    start_demo
    get manage_staffs_url
    assert_select "form[action=?]", import_staffs_path, 0
    assert_select "form[action=?]", paste_confirm_staffs_path, 1
    post share_link_url
    get board_rotation_groups_url
    assert_select "a[href=?]", edit_site_rule_path, 0
    assert_select "a[href=?]", staff_reports_path, 0
    assert_select "a[href^=?]", records_path, 0
  end

  test "本物のアカウントでは、CSV・現場のルールのボタンはそのまま出る" do
    sign_in_as users(:one)
    get manage_staffs_url
    assert_select "form[action=?]", import_staffs_path, 1
    get board_rotation_groups_url
    assert_select "a[href=?]", edit_site_rule_path, 1
  end

  private

  def sign_out_cookie = cookies.delete("session_id")
end
