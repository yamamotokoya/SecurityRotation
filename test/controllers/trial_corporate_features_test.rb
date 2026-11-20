require "test_helper"

# 試用中は法人の機能を使え、試用のあとは今までの個人と同じ扱いに戻す(Organization の先頭)。
# 試用中に作ったデータは消さないが、使い続けられないようにする(課金の抜け道を作らない)
class TrialCorporateFeaturesTest < ActionDispatch::IntegrationTest
  setup do
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_started_at: 3.days.ago, trial_ends_at: 10.days.from_now)
  end

  def end_trial!(**attrs)
    # 選ぶ画面はもう出したことにする(ここでは開け閉めだけを見る)
    @organization.update!(trial_ends_at: 1.day.ago, plan_choice_shown_at: 1.hour.ago, **attrs)
  end

  test "試用中: 現場とログインできる人を足せ、CSV とトラブル報告を使える" do
    sign_in_as users(:one)
    assert_difference("Site.count", 1) { post organization_sites_url, params: { site: { name: "試用で足した現場" } } }
    assert_difference("User.count", 1) do
      post organization_users_url, params: { user: { email_address: "trial-admin@example.com", password: "secret-pass-1", role: "admin" } }
    end
    get organization_path
    assert_select ".trial-features-note", text: /試用が終わると、使えるのはいちばん先に作った現場と、いちばん先に登録した管理者だけ/
    assert_select ".plan-guide", count: 0
    get trouble_reports_path
    assert_select ".trouble-plan-guide", count: 0
    get records_path
    assert_select "#csv-export form"
  end

  test "試用のあと: 2つ目の現場は切り替えられず、会社の設定に「法人プランで使えます」と出る。データは残る" do
    sign_in_as users(:one), site: sites(:two) # 試用中に2つ目の現場を選んでいた
    end_trial!
    patch current_site_path, params: { site_id: sites(:two).id }
    assert_equal "その現場は選べません。", flash[:alert]
    get organization_path
    assert_response :success
    rows = css_select(".data-table tr").select { |row| row.text.include?("現場2") || row.css("input[value='現場2']").any? }
    assert rows.any? { |row| row.text.include?("試用が終わったため、今は開けません。法人プランで使えます（データは残っています）。") }
    assert Site.exists?(sites(:two).id)

    # 前に選んでいた現場がセッションに残っていても使わない(いちばん先の現場を開く。切り替えの欄も出さない)
    get staffs_path
    assert_response :success
    assert_select ".site-switcher", count: 0
    assert_select ".work-site-name", text: "現場1"

    # 法人プランにすれば、そのまま使える
    @organization.update!(plan: "corporate")
    patch current_site_path, params: { site_id: sites(:two).id }
    assert_equal "「現場2」に切り替えました。", flash[:notice]
  end

  test "試用のあと: 試用中に足したログインできる人は、ログインできず案内が出る。ログインしたままの人も次に開いたときに外す" do
    added = @organization.users.create!(email_address: "added-admin@example.com", password: "password1", role: "admin")
    sign_in_as added
    get rotation_path
    assert_response :success

    end_trial!
    get rotation_path
    assert_redirected_to new_session_path
    assert_equal Authentication::PLAN_LOCKED_MESSAGE, flash[:alert]
    assert_not Session.exists?(user_id: added.id)

    post session_path, params: { email_address: "added-admin@example.com", password: "password1" }
    assert_redirected_to new_session_path
    assert_equal Authentication::PLAN_LOCKED_MESSAGE, flash[:alert]
    assert_not Session.exists?(user_id: added.id)
    post session_path, params: { email_address: users(:two).email_address, password: "password" } # 現場の責任者
    assert_equal Authentication::PLAN_LOCKED_MESSAGE, flash[:alert]

    # いちばん先に登録した管理者はログインでき、会社の設定に「ログインできません」と出る
    post session_path, params: { email_address: users(:one).email_address, password: "password" }
    assert_redirected_to root_url
    get organization_path
    assert_select "td", text: /added-admin@example.com\s*試用が終わったため、今はログインできません。法人プランで使えます。/

    # 法人プランにすると、またログインできる
    @organization.update!(plan: "corporate")
    post session_path, params: { email_address: "added-admin@example.com", password: "password1" }
    assert_redirected_to root_url
  end

  test "試用のあと: 支払っていても、法人の機能(CSV・トラブル報告)は使えない" do
    end_trial!(stripe_subscription_id: "sub_test", subscription_status: "active")
    sign_in_as users(:one)
    get record_export_path(kind: "attendance", from: Date.current.iso8601, to: Date.current.iso8601)
    assert_redirected_to records_path
    get trouble_reports_path
    assert_match "トラブル報告は法人プランで使えます。", response.body
    assert_difference("Site.count", 0) { post organization_sites_url, params: { site: { name: "3つ目" } } }
  end

  test "試用のあと: 使えなくなった現場の共有リンクとスタッフからの報告は開かない。使える現場のリンクは今まで通り" do
    tokens = [ sites(:one), sites(:two) ].to_h do |site|
      work_day = Current.set(site:) { WorkDay.create!(date: Date.current) }
      work_day.issue_share_token!
      Site.unscoped.where(id: site.id).update_all(staff_reports_enabled: true)
      [ site, work_day.share_token ]
    end
    end_trial!
    get shared_schedule_path(tokens[sites(:one)])
    assert_response :success
    get shared_schedule_path(tokens[sites(:two)])
    assert_response :not_found
    get shared_report_path(tokens[sites(:two)])
    assert_response :not_found
    assert_match "今は報告を受け付けていません", response.body
  end

  test "試用中に足した管理者は、申し込んだ本人(いちばん先の管理者)を現場の責任者に変えられない。ほかの人は変えられる" do
    added = @organization.users.create!(email_address: "added-admin@example.com", password: "password1", role: "admin")
    sign_in_as added
    patch organization_user_path(users(:one)), params: { user: { role: "manager" } }
    assert_redirected_to organization_path
    assert_match "申し込んだ管理者（いちばん先に登録した管理者）は、個人プランでは現場の責任者に変えられません。", flash[:alert]
    assert users(:one).reload.admin?

    # 試用のあとも本人はログインできる
    end_trial!
    assert users(:one).login_allowed?

    # 法人なら変えられる
    @organization.update!(plan: "corporate")
    assert users(:one).reload.update(role: "manager")
  end

  test "いちばん先の管理者を削除すると、次に古い管理者が試用のあとにログインできる" do
    added = @organization.users.create!(email_address: "added-admin@example.com", password: "password1", role: "admin")
    end_trial!
    assert_not added.login_allowed?
    users(:one).destroy!
    assert added.reload.login_allowed?
    post session_path, params: { email_address: "added-admin@example.com", password: "password1" }
    assert_redirected_to root_url
  end

  test "法人から個人に戻した会社・試用の日の無い個人の会社でも、現場とログインはいちばん先の分だけ" do
    added = @organization.users.create!(email_address: "added-admin@example.com", password: "password1", role: "admin")
    [ { plan: "corporate", trial_ends_at: 40.days.ago }, { plan: "personal", trial_started_at: nil, trial_ends_at: nil } ].each do |attrs|
      @organization.update!(**attrs)
      @organization.update!(plan: "personal") # rake の organizations:personal と同じ
      assert_equal [ sites(:one).id ], @organization.usable_sites.ids, attrs.inspect
      assert users(:one).reload.login_allowed?
      assert_not added.reload.login_allowed?, attrs.inspect
      assert_not users(:two).reload.login_allowed?
    end
    post session_path, params: { email_address: "added-admin@example.com", password: "password1" }
    assert_equal Authentication::PLAN_LOCKED_MESSAGE, flash[:alert]
  end
end
