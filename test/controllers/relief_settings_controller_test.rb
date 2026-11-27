require "test_helper"

# 休憩回しの登録(設定▾の中。ReliefSettingsController の先頭)。決めるのは休憩回しの範囲(Site#shared_relief)だけ。
# 配置場所ごとに「どのローテーションの休憩回しが入るか」を選ぶ欄は 2026-11-26 に外した
class ReliefSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @west = RotationGroup.create!(name: "西園", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    @office = Post.create!(name: "西園本部", rotation_type: "single_post")
  end

  test "設定▾から開け、休憩回しの範囲だけを選ぶ1画面になっている(配置場所ごとのチェックは出ない)" do
    get relief_setting_url
    assert_response :success
    assert_select "h1", text: "休憩回しの登録"
    assert_select "summary.nav-settings-toggle.nav-link-active"
    assert_select ".nav-settings-panel a.is-current", text: "休憩回しの登録"

    # 休憩回しの範囲(標準はすべての配置場所に入る。ROADMAP 2-16)
    assert_select "#relief-mode h3", text: "休憩回しの範囲"
    assert_select "#relief-mode form[action=?]", relief_setting_path
    assert_select "#relief-mode input[name=shared_relief][value='1'][checked]"
    assert_select "#relief-mode .type-radio-card:first-of-type .type-title", text: "すべての配置場所に入る（標準）"
    assert_select "#relief-mode .type-title", text: "ローテーションごと・配置場所ごとに付ける"

    # 配置場所ごとに休憩回しを選ぶ欄は無い
    assert_select "#relief-posts", count: 0
    assert_select "input[type=checkbox]", count: 0
    assert_select "form[action=?]", "/relief_setting/posts", count: 0
    assert_no_match(/置き場所|席|班(?!長)/, css_select("main").text)
  end

  test "休憩回しの範囲を切り替えると、今の現場だけ保存して休憩回しの登録へ戻る" do
    patch relief_setting_url, params: { shared_relief: "0" }
    assert_redirected_to relief_setting_url
    assert_match "休憩回しの範囲を「ローテーションごと・配置場所ごとに付ける」にしました。次に時間割を作るときから使います。", flash[:notice]
    assert_not sites(:one).reload.shared_relief?
    assert sites(:two).reload.shared_relief?, "ほかの現場の設定は変わらない"

    patch relief_setting_url, params: { shared_relief: "1" }
    assert_match "休憩回しの範囲を「すべての配置場所に入る」にしました", flash[:notice]
    assert sites(:one).reload.shared_relief?
  end

  test "ローテーションの画面からは休憩回しの範囲の設定を外し、休憩回しの登録へのリンクだけにする" do
    get rotation_groups_url
    assert_select "#relief-mode", count: 0
    assert_select "input[name=shared_relief]", count: 0
    assert_select ".relief-mode-moved a[href=?]", relief_setting_path, text: "休憩回しの登録"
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
