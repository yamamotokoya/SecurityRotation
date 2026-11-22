require "test_helper"

# 休憩回しの登録(設定▾の中。ReliefSettingsController の先頭)。
# 休憩回しの範囲(Site#shared_relief)と、ローテーションの休憩回しが入る配置場所(Post#relief_rotation_group。ふだんは畳む欄)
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

    # ふだんは畳んでおく(設定が1つも無いとき)
    assert_select "details#relief-posts:not([open])"
    assert_select "details#relief-posts summary .relief-posts-title", text: "近い配置場所どうしで休憩回しを回したいとき"
    assert_select "details#relief-posts summary .relief-posts-state", text: "ふだんは使わなくてよい設定です"

    # ローテーションごとに、交代ありの配置だけのチェック(ローテーションの中の配置場所・例外専用・交代なしの配置は出さない)
    assert_select "#relief-posts .relief-rotation-head strong", text: "西園ローテーションの休憩回しが交代に入る配置場所"
    assert_select "#relief-posts .relief-rotation-head strong", text: "東園ローテーションの休憩回しが交代に入る配置場所"
    names = css_select(".relief-post-name strong").map { |node| node.text.strip }.uniq
    assert_includes names, "東口"
    assert_includes names, "西園本部"
    assert_empty names & %w[西1 臨時 救護室]
    assert_select "input[type=checkbox][name=?][value=?]", "relief[#{@office.id}][]", @west.id.to_s
    assert_select "input[type=checkbox][name=?][value=?]", "relief[#{@office.id}][]", @east.id.to_s
    assert_select "input[type=checkbox][checked]", count: 0
    assert_select "input[type=hidden][name=?][value='']", "relief[#{@office.id}][]", count: 1
    assert_select ".relief-post-owner:not([hidden])", count: 0
    # 説明: チェック=どの休憩回しが交代に入るか(専属の休憩回しを作るのではない)
    assert_select "#relief-posts .relief-mode-lead", text: /チェックした配置場所の人が休憩に行くとき、そのローテーションの休憩回しが交代に入ります。/
    assert_select "#relief-posts .relief-mode-lead", text: /チェックしていない配置場所には、どの休憩回しでも入ります。/
    assert_select "#relief-posts .relief-mode-lead", text: /チェックしても、休憩回しの人は増えません。/
    # どれも 8:00〜17:00・30分交代なので、入れない配置場所は無い
    assert_select "input[type=checkbox][disabled]", count: 0
    assert_select ".relief-unfit", count: 0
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

  test "ローテーションごとにチェックして、まとめて保存できる(外すと現場全体。保存のあとは開いたまま)" do
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @west.id ], @gate.id => [ "", @east.id ] } }
    assert_redirected_to relief_setting_url(anchor: "relief-posts")
    assert_match "休憩回しが入る配置場所を保存しました", flash[:notice]
    assert_equal @west, @office.reload.relief_rotation_group
    assert_equal @east, @gate.reload.relief_rotation_group

    follow_redirect!
    assert_select "details#relief-posts[open]"
    assert_select "details#relief-posts .relief-posts-state", text: "2か所を決めています"
    assert_select "input[type=checkbox][name=?][value=?][checked]", "relief[#{@office.id}][]", @west.id.to_s
    assert_select "input[type=checkbox][name=?][value=?]:not([checked])", "relief[#{@office.id}][]", @east.id.to_s
    # ほかのローテーションでチェック済みの配置場所には「◯◯で担当」
    assert_select "#relief_#{@east.id}_#{@office.id} + .relief-post-name .relief-post-owner:not([hidden])", text: "西園で担当"
    assert_select "#relief_#{@west.id}_#{@office.id} + .relief-post-name .relief-post-owner[hidden]"

    # チェックを外す(空の値だけ届く)と現場全体に戻る。ほかはそのまま
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "" ], @gate.id => [ "", @east.id ] } }
    assert_nil @office.reload.relief_rotation_group_id, "チェックを外すと現場全体に戻る"
    assert_equal @east, @gate.reload.relief_rotation_group

    # 全部外して保存しても、保存のあとは開いたまま。次に開いたときは畳む
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "" ], @gate.id => [ "" ] } }
    assert_nil @gate.reload.relief_rotation_group_id
    follow_redirect!
    assert_select "details#relief-posts[open]"
    get relief_setting_url
    assert_select "details#relief-posts:not([open])"
  end

  test "1つの配置場所を2つのローテーションで同時にチェックしたら、何も保存せずにその行に知らせる" do
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @west.id, @east.id ], @gate.id => [ "", @east.id ] } }
    assert_response :unprocessable_entity
    assert_equal ReliefSettingsController::RELIEF_ONE_ROTATION_ERROR, flash[:alert]
    assert_nil @office.reload.relief_rotation_group_id
    assert_nil @gate.reload.relief_rotation_group_id, "ほかの配置場所も保存しない"

    assert_select "details#relief-posts[open]"
    assert_select ".relief-post-row.has-error", count: 2
    assert_select "#relief_#{@west.id}_#{@office.id}[checked]"
    assert_select "#relief_#{@east.id}_#{@office.id}[checked]"
    assert_select "#relief_#{@east.id}_#{@gate.id}[checked]", 1, "送ったチェックは残す"
    assert_select ".relief-post-row.has-error .relief-post-error", text: ReliefSettingsController::RELIEF_ONE_ROTATION_ERROR
  end

  test "ほかの現場・会社のローテーションは選べず、1つでも選べないものがあれば何も保存しない" do
    other_group = Current.set(site: sites(:other)) { rotation("よその園") }
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @west.id ], @gate.id => [ "", other_group.id ] } }
    assert_response :unprocessable_entity
    assert_select ".relief-post-row.has-error .relief-post-error", text: Post::RELIEF_SCOPE_ERROR
    assert_nil @office.reload.relief_rotation_group_id
    assert_nil @gate.reload.relief_rotation_group_id

    # 交代ありの配置でないもの(1つの班のローテーション・同じ現場の交代ありの配置の班)も選べない
    single = RotationGroup.create!(name: "単独の班", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", single.id ] } }
    assert_response :unprocessable_entity
    assert_nil @office.reload.relief_rotation_group_id
  end

  test "ほかの現場・会社の配置場所や、交代ありの配置でない配置場所を送っても保存しない" do
    other_post = Current.set(site: sites(:two)) { Post.create!(name: "現場2の配置", rotation_type: "single_post") }
    outsider = Current.set(site: sites(:other)) { Post.create!(name: "よその配置", rotation_type: "single_post") }
    patch relief_setting_posts_url, params: { relief: { other_post.id => [ @west.id ], outsider.id => [ @west.id ], @in_west.id => [ @east.id ],
                                                        @fixed.id => [ @west.id ], @exception.id => [ @west.id ] } }
    assert_redirected_to relief_setting_url(anchor: "relief-posts")
    assert_match "変更はありませんでした", flash[:notice]
    assert_nil Post.unscoped.find(other_post.id).relief_rotation_group_id
    assert_nil Post.unscoped.find(outsider.id).relief_rotation_group_id
    [ @in_west, @fixed, @exception ].each { |post| assert_nil post.reload.relief_rotation_group_id }
  end

  test "1つでも決めていれば、最初から開く" do
    @office.update!(relief_rotation_group: @east)
    get relief_setting_url
    assert_select "details#relief-posts[open]"
    assert_select "details#relief-posts .relief-posts-state", text: "1か所を決めています"
    assert_select "#relief_#{@east.id}_#{@office.id}[checked]"
  end

  test "ローテーションごと・配置場所ごとに付けるときは、チェックしていない交代ありの配置はその中だけで回すと説明する" do
    sites(:one).update!(shared_relief: false)
    get relief_setting_url
    assert_select "#relief-posts .relief-mode-lead", text: /チェックしていない交代ありの配置は、その配置場所の中だけで休憩を回します/
    assert_select "#relief-posts .relief-mode-lead", text: /どの休憩回しでも入ります/, count: 0
  end

  # ローテーションごとの一覧の1行(fieldset の中の配置場所の行)
  def relief_row(rotation_name, post_name)
    set = css_select(".relief-rotation").find { |node| node.at_css(".relief-rotation-head strong").text.start_with?(rotation_name) }
    set.css(".relief-post-row").find { |row| row.at_css(".relief-post-name strong").text == post_name }
  end

  test "勤務時間が重ならない交代ありの配置(夜勤)はチェックできず、入れない配置場所として畳む" do
    night = RotationGroup.for_post!(@gate)
    night.update!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("09:00"))
    @west.update!(start_time: Time.zone.parse("08:30"), end_time: Time.zone.parse("17:00"))
    get relief_setting_url

    # 西園(08:30〜17:00)と東園(08:00〜17:00)のどちらとも重ならない(翌朝の 8:00〜9:00 は次の勤務日の分)
    %w[西園 東園].each do |name|
      row = relief_row(name, "東口")
      assert row.at_css("input[type=checkbox][disabled]"), "#{name}: 時間が重ならない配置場所はチェックできない"
      assert_includes row.text, "時間が重ならないため、この休憩回しは入れません（18:00〜翌09:00）"
      assert_not_includes row.text, "チェックを外して"
      assert row.ancestors(".relief-unfit").any?, "#{name}: 入れない配置場所として畳む"
    end
    # どのローテーションとも重ならないので、ローテーションごとに畳む
    assert_select "details.relief-unfit:not([open]) > summary", text: "入れない配置場所（1か所）", count: css_select(".relief-rotation").size
    # 重なる西園本部は、ふだんどおりチェックできる(畳んだ欄の外)
    office = relief_row("西園", "西園本部")
    assert_nil office.at_css("input[disabled]")
    assert_empty office.ancestors(".relief-unfit")
    assert_no_match(/置き場所|席|班(?!長)/, css_select("main").text)
  end

  test "交代間隔が違う・区切りの時刻がずれる配置場所もチェックできない" do
    RotationGroup.for_post!(@office).update!(slot_duration_minutes: 60)
    RotationGroup.for_post!(@gate).update!(start_time: Time.zone.parse("08:15"))
    get relief_setting_url

    office = relief_row("西園", "西園本部")
    assert office.at_css("input[type=checkbox][disabled]")
    assert_includes office.text, "交代間隔が違うため、この休憩回しは入れません（60分交代）"
    gate = relief_row("西園", "東口")
    assert gate.at_css("input[type=checkbox][disabled]")
    assert_includes gate.text, "コマの区切りの時刻がずれるため、この休憩回しは入れません"
    rotations = css_select(".relief-rotation").size
    assert_select "details.relief-unfit > summary", text: "入れない配置場所（2か所）", count: rotations
    # 前の文言(チェックしても、その中だけで回す)は出さない
    assert_no_match "チェックしても、この配置場所の中だけで休憩を回します", response.body
  end

  test "入れない組み合わせを新しく選んで送っても保存せず、その行に知らせる(ほかも保存しない)" do
    night = RotationGroup.for_post!(@gate)
    night.update!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("09:00"))
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @west.id ], @gate.id => [ "", @west.id ] } }
    assert_response :unprocessable_entity
    assert_equal ReliefSettingsController::RELIEF_MISFIT_ERROR, flash[:alert]
    assert_nil @gate.reload.relief_rotation_group_id
    assert_nil @office.reload.relief_rotation_group_id, "ほかの配置場所も保存しない"

    row = relief_row("西園", "東口")
    assert_includes row["class"], "has-error"
    assert row.at_css("input[checked]:not([disabled])"), "送ったチェックは外せる形で残す"
    assert_includes row.at_css(".relief-post-error").text, ReliefSettingsController::RELIEF_MISFIT_ERROR
  end

  test "前に保存した、入れない組み合わせは外せるようにして知らせ、そのままでも保存できる" do
    @gate.update!(relief_rotation_group: @west)
    night = RotationGroup.for_post!(@gate)
    night.update!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("09:00"))
    get relief_setting_url
    row = relief_row("西園", "東口")
    assert row.at_css("input[type=checkbox][checked]:not([disabled])")
    assert_empty row.ancestors(".relief-unfit"), "外せるように上に残す"
    assert_includes row.at_css(".relief-post-note.is-warn").text, "時間が重ならないため、この休憩回しは入れません（18:00〜翌09:00）。チェックを外して保存してください。"

    # ほかを変えて保存しても、前の分はそのまま残る(作り手の設定を消さない)
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @east.id ], @gate.id => [ "", @west.id ] } }
    assert_redirected_to relief_setting_url(anchor: "relief-posts")
    assert_equal @west, @gate.reload.relief_rotation_group
    # 外すと現場全体に戻る
    patch relief_setting_posts_url, params: { relief: { @office.id => [ "", @east.id ], @gate.id => [ "" ] } }
    assert_nil @gate.reload.relief_rotation_group_id
  end

  test "画面の入れない判定は、時間割の計算(SharedReliefScheduler.relief_choices)と同じ" do
    night = RotationGroup.for_post!(@gate)
    night.update!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("09:00"))
    office = RotationGroup.for_post!(@office)
    date = Current.work_date
    [ [ night, true ], [ office, false ] ].each do |group, unfit|
      slots = [ group, @west ].to_h { |g| [ g, SharedReliefScheduler.minute_slots(g, date) ] }
      Post.find_by(name: group.name).update_column(:relief_rotation_group_id, @west.id)
      group.reload
      choices = SharedReliefScheduler.relief_choices(slots.keys, slots)
      assert_equal unfit, choices[:alone].include?(group)
      assert_equal unfit, SharedReliefScheduler.relief_misfit([ @west, slots[@west] ], [ group, slots[group] ]).present?
    end
  end

  test "交代ありの配置が無ければ、配置場所の登録・編集へ案内する" do
    Post.where(rotation_type: "single_post").find_each { |post| post.update!(rotation_type: "fixed") }
    get relief_setting_url
    assert_select ".relief-posts-empty a[href=?]", manage_posts_path, text: "配置場所の登録・編集"
    assert_select "#relief-posts form", count: 0
  end

  test "ローテーションが無ければ、チェックは出さずにローテーションの登録・編集へ案内する" do
    @in_west.destroy!
    RotationGroup.multi_post.find_each(&:destroy!)
    get relief_setting_url
    assert_select "#relief-posts input[type=checkbox]", count: 0
    assert_select "#relief-posts .relief-posts-empty a[href=?]", rotation_groups_path, text: "ローテーションの登録・編集"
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
    assert_select ".relief-choice-help", text: /今は「西園」ローテーションの休憩回しが入ります/
    @office.update!(relief_rotation_group: nil)
    get edit_post_url(@office)
    assert_select ".relief-choice-help", text: /今は決めていません（現場全体）/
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
    assert_select ".rest-relief-choice", text: /「西園本部」は「西園」ローテーションの休憩回しが入る配置場所にしていますが/
    assert_select ".rest-relief-choice a[href=?]", relief_setting_path(anchor: "relief-posts")

    token = WorkDay.for(date).tap(&:issue_share_token!).share_token
    get shared_schedule_url(token)
    assert_response :success
    assert_no_match "休憩回しが入る配置場所", response.body
    assert_no_match "西園」ローテーションの休憩回しが入る", response.body
  end
end
