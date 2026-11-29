require "test_helper"

# 休憩回しの範囲の切り替え(配置の画面。ReliefSettingsController の先頭)。決めるのは休憩回しの範囲(Site#shared_relief)だけ。
# 配置場所ごとに「どのローテーションの休憩回しが入るか」を選ぶ欄は 2026-11-26 に外した
class ReliefSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @west = RotationGroup.create!(name: "西園", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    @office = Post.create!(name: "西園本部", rotation_type: "single_post")
  end

  test "配置の画面に［全体で回す｜ローテーションごと］を出し、今の側を塗る。設定▾からは外した" do
    get rotation_url
    assert_response :success
    assert_select "#relief-mode form[action=?]", relief_setting_path
    assert_select "#relief-mode button.is-current[name=shared_relief][value='1'][aria-pressed=true]", text: "全体で回す"
    assert_select "#relief-mode button[name=shared_relief][value='0'][aria-pressed=false]", text: "ローテーションごと"
    assert_select ".nav-settings-panel a", text: "休憩回しの登録", count: 0

    # 前の画面の URL は配置の画面へ
    get "/relief_setting"
    assert_redirected_to "/rotation"
  end

  test "切り替えると今の現場だけ保存して配置の画面へ戻り、手動で入れた休憩回しの振り分けは消す" do
    work_day = WorkDay.for(Date.current)
    work_day.update!(standby_groups: { "east" => [ 1 ] })
    patch relief_setting_url, params: { shared_relief: "0" }
    # 一番上の知らせは出さず、切り替えの所へ戻す(また下へスクロールし直さなくてよい)
    assert_redirected_to rotation_url(anchor: "relief-mode")
    assert_no_match(/休憩回し/, flash[:notice].to_s)
    assert_not sites(:one).reload.shared_relief?
    assert sites(:two).reload.shared_relief?, "ほかの現場の設定は変わらない"
    assert_empty work_day.reload.standby_groups

    get rotation_url
    assert_select "#relief-mode button.is-current", text: "ローテーションごと"
    assert_select "#relief-mode .relief-switch-help", text: /ローテーションごと・交代ありの配置ごとに付けます/
  end

  test "時間割を作ってある日に切り替えると、配置の画面に時間割が前のままだと知らせる" do
    staff = Staff.create!(name: "知らせ確認", staff_type: "アルバイト")
    ScheduleSlot.create!(rotation_group: @west, staff:, work_date: Date.current,
                         start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))
    WorkDay.for(Date.current).update!(assignments: { @office.id.to_s => [ staff.id ] })
    patch relief_setting_url, params: { shared_relief: "0" }
    assert WorkDay.for(Date.current).schedule_outdated
    # 切り替えの所へ戻すと知らせが画面の外になるので、知らせの所へ戻す
    assert_redirected_to rotation_url(anchor: "schedule-outdated")
    follow_redirect!
    assert_select "#schedule-outdated", text: /まだ前の配置のままです/
  end

  test "ローテーションの画面には休憩回しの範囲の選択を出さず、配置の画面で切り替えると案内する" do
    get rotation_groups_url
    assert_select "input[name=shared_relief]", count: 0
    assert_select ".relief-mode-moved a[href=?]", rotation_path, text: "配置"
  end

  test "配置場所の編集画面には、休憩回しの説明も選択も出さない" do
    get edit_post_url(@office)
    assert_response :success
    assert_select ".relief-choice-help", count: 0
    assert_select "select[name*=relief_rotation_group_id]", count: 0
  end

  test "配置場所の編集から relief_rotation_group_id を送っても変わらない" do
    patch post_url(@office), params: { post: { name: "西園本部", relief_rotation_group_id: @west.id } }
    assert_nil @office.reload.relief_rotation_group_id
  end

  test "前に配置場所ごとに選んであっても、時間割の画面に休憩回しの選び方の知らせは出ない" do
    date = Date.current
    @west.update!(slot_duration_minutes: 60)
    in_west = %w[西1 西2 西3].map { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "西園") }
    [ @office, *in_west ].each { |post| post.update!(base_post: true) }
    @office.update_column(:relief_rotation_group_id, @west.id)
    6.times { |i| Staff.create!(name: "出勤#{i + 1}", staff_type: "アルバイト").work_histories.create!(work_date: date) }
    assert_equal :created, DailyPlanBuilder.new(date:).call.status

    get board_rotation_groups_url
    assert_response :success
    assert_select ".rest-relief-choice", count: 0
    assert_no_match "休憩回しが入る配置場所", response.body
  end
end
