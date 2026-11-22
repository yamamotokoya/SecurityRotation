require "test_helper"

# 休憩回しの登録(設定▾の中。ReliefSettingsController の先頭)。
# 休憩回しの範囲(Site#shared_relief)と、交代ありの配置ごとの休憩に入る休憩回し(Post#relief_rotation_group)
class ReliefSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @west = rotation("西園")
    @east = rotation("東園")
    @office = Post.create!(name: "西園本部", rotation_type: "single_post")
    @gate = Post.create!(name: "東口", rotation_type: "single_post")
    @in_west = Post.create!(name: "西1", rotation_type: "multi_post", rotation_group_code: "西園")
    @exception = Post.create!(name: "臨時", exception_only: true)
    @fixed = Post.create!(name: "救護室", rotation_type: "fixed")
  end

  def rotation(name, minutes: 30)
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: minutes)
  end

  test "設定▾から開け、休憩回しの範囲と交代ありの配置の一覧が出る" do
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

    # 交代ありの配置だけ(ローテーションの中の配置場所・例外専用・交代なしの配置は出さない)
    names = css_select(".relief-post-name strong").map { |node| node.text.strip }
    assert_includes names, "東口"
    assert_includes names, "西園本部"
    assert_empty names & %w[西1 臨時 救護室]
    assert_select "select[name=?]", "relief[#{@office.id}]" do
      assert_select "option", text: "現場全体"
      assert_select "option[value=?]", @west.id.to_s, text: "西園ローテーション"
      assert_select "option[value=?]", @east.id.to_s, text: "東園ローテーション"
    end
    assert_select "#relief-posts input[type=submit][value=?]", "保存する"
    assert_select ".btn-primary", count: 0, text: "保存する"
    assert_no_match(/置き場所|席|班(?!長)/, css_select("main").text)
  end

  test "休憩回しの範囲を切り替えると、今の現場だけ保存して休憩回しの登録へ戻る" do
    patch relief_setting_url, params: { shared_relief: "0" }
    assert_redirected_to relief_setting_url(anchor: "relief-mode")
    assert_match "休憩回しの範囲を「ローテーションごと・配置場所ごとに付ける」にしました。次に時間割を作るときから使います。", flash[:notice]
    assert_not sites(:one).reload.shared_relief?
    assert sites(:two).reload.shared_relief?, "ほかの現場の設定は変わらない"

    patch relief_setting_url, params: { shared_relief: "1" }
    assert_match "休憩回しの範囲を「すべての配置場所に入る」にしました", flash[:notice]
    assert sites(:one).reload.shared_relief?
  end

  test "交代ありの配置ごとの休憩に入る休憩回しを、まとめて保存できる(戻すのも同じ画面)" do
    patch relief_setting_posts_url, params: { relief: { @office.id => @west.id, @gate.id => @east.id } }
    assert_redirected_to relief_setting_url(anchor: "relief-posts")
    assert_match "休憩に入る休憩回しを保存しました", flash[:notice]
    assert_equal @west, @office.reload.relief_rotation_group
    assert_equal @east, @gate.reload.relief_rotation_group

    follow_redirect!
    assert_select "select[name=?] option[selected][value=?]", "relief[#{@office.id}]", @west.id.to_s

    patch relief_setting_posts_url, params: { relief: { @office.id => "", @gate.id => @east.id } }
    assert_nil @office.reload.relief_rotation_group_id, "「現場全体」に戻せる"
    assert_equal @east, @gate.reload.relief_rotation_group
  end

  test "ほかの現場・会社のローテーションは選べず、1つでも選べないものがあれば何も保存しない" do
    other_group = Current.set(site: sites(:other)) { rotation("よその園") }
    patch relief_setting_posts_url, params: { relief: { @office.id => @west.id, @gate.id => other_group.id } }
    assert_response :unprocessable_entity
    assert_select ".relief-post-row.has-error .relief-post-error", text: Post::RELIEF_SCOPE_ERROR
    assert_nil @office.reload.relief_rotation_group_id
    assert_nil @gate.reload.relief_rotation_group_id

    # 交代ありの配置でないもの(1つの班のローテーション・同じ現場の交代ありの配置の班)も選べない
    single = RotationGroup.create!(name: "単独の班", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    patch relief_setting_posts_url, params: { relief: { @office.id => single.id } }
    assert_response :unprocessable_entity
    assert_nil @office.reload.relief_rotation_group_id
  end

  test "ほかの現場・会社の配置場所や、交代ありの配置でない配置場所を送っても保存しない" do
    other_post = Current.set(site: sites(:two)) { Post.create!(name: "現場2の配置", rotation_type: "single_post") }
    outsider = Current.set(site: sites(:other)) { Post.create!(name: "よその配置", rotation_type: "single_post") }
    patch relief_setting_posts_url, params: { relief: { other_post.id => @west.id, outsider.id => @west.id, @in_west.id => @east.id,
                                                        @fixed.id => @west.id, @exception.id => @west.id } }
    assert_redirected_to relief_setting_url(anchor: "relief-posts")
    assert_match "変更はありませんでした", flash[:notice]
    assert_nil Post.unscoped.find(other_post.id).relief_rotation_group_id
    assert_nil Post.unscoped.find(outsider.id).relief_rotation_group_id
    [ @in_west, @fixed, @exception ].each { |post| assert_nil post.reload.relief_rotation_group_id }
  end

  test "交代ありの配置が無ければ、配置場所の登録・編集へ案内する" do
    Post.where(rotation_type: "single_post").find_each { |post| post.update!(rotation_type: "fixed") }
    get relief_setting_url
    assert_select ".relief-posts-empty a[href=?]", manage_posts_path, text: "配置場所の登録・編集"
    assert_select "#relief-posts form", count: 0
  end

  test "ローテーションが無ければ「現場全体」だけで、ローテーションの登録・編集へ案内する" do
    @in_west.destroy!
    RotationGroup.multi_post.find_each(&:destroy!)
    get relief_setting_url
    assert_select "select[name=?] option", "relief[#{@office.id}]", count: 1
    assert_select "#relief-posts a[href=?]", rotation_groups_path, text: "ローテーションの登録・編集"
  end

  test "ローテーションの画面からは休憩回しの範囲の設定を外し、休憩回しの登録へのリンクだけにする" do
    get rotation_groups_url
    assert_select "#relief-mode", count: 0
    assert_select "input[name=shared_relief]", count: 0
    assert_select ".relief-mode-moved a[href=?]", relief_setting_path, text: "休憩回しの登録"
  end

  test "配置場所の編集画面は、交代ありの配置のとき休憩回しの登録へのリンクと今の選び方を出す(選択は出さない)" do
    @office.update!(relief_rotation_group: @west)
    get edit_post_url(@office)
    assert_select ".relief-choice-help a[href=?]", relief_setting_path(anchor: "relief-posts")
    assert_select ".relief-choice-help", text: /今は「西園ローテーション」です/
    assert_select "select[name*=relief_rotation_group_id]", count: 0
  end

  test "配置場所の編集から relief_rotation_group_id を送っても変わらない(入口は休憩回しの登録だけ)" do
    patch post_url(@office), params: { post: { name: "西園本部", relief_rotation_group_id: @west.id } }
    assert_nil @office.reload.relief_rotation_group_id
  end

  test "時間割の画面に、選んだ休憩回しが入れない日の知らせを出す(共有リンクには出さない)" do
    date = Date.current
    @west.update!(slot_duration_minutes: 60)
    %w[西2 西3].each { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "西園") }
    [ @office, @in_west, *Post.where(name: %w[西2 西3]) ].each { |post| post.update!(base_post: true) }
    @office.update!(relief_rotation_group: @west)
    6.times { |i| Staff.create!(name: "出勤#{i + 1}", staff_type: "アルバイト").work_histories.create!(work_date: date) }
    assert_equal :created, DailyPlanBuilder.new(date:).call.status

    get board_rotation_groups_url
    assert_response :success
    assert_select ".rest-relief-choice", text: /「西園本部」は休憩に入る休憩回しに「西園」を選んでいますが/
    assert_select ".rest-relief-choice a[href=?]", relief_setting_path(anchor: "relief-posts")

    token = WorkDay.for(date).tap(&:issue_share_token!).share_token
    get shared_schedule_url(token)
    assert_response :success
    assert_no_match "休憩に入る休憩回し", response.body
    assert_no_match "西園」を選んでいますが", response.body
  end
end
