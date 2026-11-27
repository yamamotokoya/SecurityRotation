require "test_helper"

# 時間割の［スタッフを追加する］(2026-11-26 作り手の決め)。
# 時間割の画面 → 出勤登録の画面(staffs?add=1&return_to=…)で休みの人を出勤にし、
# 何時から・どのローテーションに入るかを選んで［追加する］→ 時間割の画面へ戻る。
# 時間割の画面から来なくても、時間割を作ったあとに出勤にした人の行には［時間割に追加］を出す
class ScheduleAddStaffTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @post = Post.create!(name: "追加ポスト", required_count: 1, rotation_type: "single_post")
    @post.post_activations.create!(active_date: Date.current)
    first = Staff.create!(name: "追加最初", employee_number: "add-1").tap { |s| s.work_histories.create!(work_date: Date.current) }
    @group = RotationGroup.create!(name: "追加グループ", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @post.id ]
    @group.staff_ids = [ first.id ]
    RotationScheduleGenerator.new(@group).call
    @late = Staff.create!(name: "追加遅番", employee_number: "add-2")
  end

  test "時間割の画面(人ごと・場所ごと・ローテーション1つ)に［スタッフを追加する］。オレンジにしない" do
    [ board_rotation_groups_path, board_rotation_groups_path(view: "place"), rotation_group_path(@group) ].each do |path|
      get path
      assert_select "a.add-staff-button[href=?]", staffs_path(add: 1, return_to: path), { text: /スタッフを追加する/ }, path
      assert_select "a.add-staff-button.btn-primary", 0
    end
  end

  test "まだ時間割が無い日は、［スタッフを追加する］も追加の流れも出さず、今までどおりの出勤登録" do
    ScheduleSlot.delete_all
    get board_rotation_groups_path
    assert_select "a.add-staff-button", 0

    @late.work_histories.create!(work_date: Date.current)
    get staffs_path(add: 1, return_to: board_rotation_groups_path)
    assert_select ".schedule-add-guide", 0
    assert_select ".schedule-add", 0
    assert_select ".daily-plan-card button", text: "配置から時間割まで作る"
  end

  test "追加の流れ: 手順を出し、出勤にした人の行で何時から・ローテーションを選んで［追加する］と、時間割の画面へ戻る" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    back = board_rotation_groups_path(view: "place")
    get staffs_path(add: 1, return_to: back)
    assert_select ".schedule-add-guide h2", "時間割にスタッフを追加する"
    assert_select "a.back-link[href=?]", back, text: /時間割に戻る/
    # 1日分を作り直すボタンは出さない
    assert_select ".daily-plan-card", 0
    # 休みの人にはまだ出さない
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)} .schedule-add", 0

    post toggle_attendance_staff_path(@late), headers: { "HTTP_REFERER" => staffs_url(add: 1, return_to: back) }
    follow_redirect!
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)} details.schedule-add[open]" do
      assert_select "form[action=?]", add_staff_to_rotation_groups_path
      # 選べる範囲は、入れられるローテーションの1コマ目〜最後のコマの始まり
      assert_select "input[type=time][name=arrival][min='08:00'][max]"
      assert_select "select[name=rotation_group_id] option[value=?]", @group.id.to_s
      assert_select "input[type=hidden][name=return_to][value=?]", back
      assert_select "button", text: "追加する"
    end

    post add_staff_to_rotation_groups_path, params: { staff_id: @late.id, rotation_group_id: @group.id, arrival: "09:00",
                                                      return_to: back, back_to: staffs_path(add: 1, return_to: back) }
    assert_redirected_to back
    assert_equal %w[09:00 09:30], @group.schedule_slots.where(staff_id: @late.id).map(&:start_label).sort
    follow_redirect!
    assert_select ".flash-notice", text: /「追加遅番」さんをローテーション「追加グループ」に入れ/
  end

  test "［追加する］で入れられないときは、出勤登録の画面へ戻してエラーを出す(選び直せる)" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    @late.work_histories.create!(work_date: Date.current)
    here = staffs_path(add: 1, return_to: board_rotation_groups_path)
    post add_staff_to_rotation_groups_path, params: { staff_id: @late.id, rotation_group_id: @group.id, arrival: "23:00",
                                                      return_to: board_rotation_groups_path, back_to: here }
    assert_redirected_to here
    follow_redirect!
    assert_select ".flash-alert", text: /来る時刻は 08:00〜09:30 の間で選んでください/

    post add_staff_to_rotation_groups_path, params: { staff_id: @late.id, rotation_group_id: "", return_to: board_rotation_groups_path, back_to: here }
    assert_redirected_to here
  end

  test "ローテーションが1つだけなら選ばずに「〜に入る」と出し、2つ以上なら選ぶ(選ばないと送れない)" do
    ScheduleSlot.where.not(rotation_group: @group).delete_all
    @late.work_histories.create!(work_date: Date.current)
    get staffs_path
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)}" do
      assert_select "input[type=hidden][name=rotation_group_id][value=?]", @group.id.to_s
      assert_select "input[type=time][name=arrival][min='08:00'][max='09:30']"
      assert_select ".schedule-add-target", text: "「追加グループ」に入る"
    end

    other_post = Post.create!(name: "追加ポスト2", required_count: 1, rotation_type: "single_post")
    other_post.post_activations.create!(active_date: Date.current)
    other = RotationGroup.create!(name: "追加第二", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    other.post_ids = [ other_post.id ]
    other.staff_ids = [ Staff.create!(name: "追加三郎", employee_number: "add-3").id ]
    RotationScheduleGenerator.new(other).call

    get staffs_path(add: 1, return_to: board_rotation_groups_path)
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)} select[name=rotation_group_id][required]" do
      assert_select "option[value='']", text: "選ぶ"
      assert_select "option[value=?]", @group.id.to_s, text: /追加グループ/
      assert_select "option[value=?]", other.id.to_s, text: /追加第二/
    end
  end

  test "時間割の画面から来なくても、時間割を作ったあとに出勤にした人には［時間割に追加］の案内を出す(畳んで)" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    @late.work_histories.create!(work_date: Date.current)
    get staffs_path
    assert_select ".schedule-add-alert", text: /時間割を作ったあとに出勤にした人が1人います/
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)} details.schedule-add:not([open]) summary", text: /時間割に追加/
    assert_select "##{ActionView::RecordIdentifier.dom_id(@late)} input[name=return_to][value=?]", staffs_path
    # ローテーションに入っている人には出さない
    assert_select ".schedule-add", 1
    # いつもの画面は［配置から時間割まで作る］のまま
    assert_select ".daily-plan-card", 1

    post add_staff_to_rotation_groups_path, params: { staff_id: @late.id, rotation_group_id: @group.id, return_to: staffs_path, back_to: staffs_path }
    assert_redirected_to staffs_path
    follow_redirect!
    assert_select ".schedule-add", 0
    assert_select ".schedule-add-alert", 0
  end

  test "追加の流れの名前の検索は、追加の流れのまま" do
    get staffs_path(add: 1, return_to: board_rotation_groups_path)
    assert_select "form.attendance-search input[type=hidden][name=add][value='1']"
    assert_select "form.attendance-search input[type=hidden][name=return_to][value=?]", board_rotation_groups_path
  end

  test "外のサイトへは戻らない" do
    get staffs_path(add: 1, return_to: "https://evil.example.com/")
    assert_select "a.back-link[href=?]", board_rotation_groups_path
  end
end
