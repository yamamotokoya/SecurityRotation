require "test_helper"

# 済んだ日(今日より前の日。WorkDay.closed? の先頭)の配置・時間割は見るだけ(2026-11-27 作り手の決め)。
# 変える操作はサーバー側で断り(JSON は 422 と一言、ボタン・フォームは帯の一言)、画面には変える道具を出さない。
# 今日・明日以降は今までどおり作れる。出勤登録だけは付け忘れの直しのため、前の日も直せる(時間割は変わらない)
class ClosedDayScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @past = Date.current - 2
    @post = Post.create!(name: "済み正門", required_count: 1, rotation_type: "single_post")
    @group = RotationGroup.create!(name: "済み正門", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @post.id ]
    @first = Staff.create!(name: "済み一郎", employee_number: "closed-1")
    @second = Staff.create!(name: "済み二郎", employee_number: "closed-2")
  end

  # その日の配置と時間割(配置場所1カ所に2人。交代で休憩)
  def plan_day!(date)
    @post.post_activations.find_or_create_by!(active_date: date)
    [ @first, @second ].each { |staff| staff.work_histories.find_or_create_by!(work_date: date) }
    WorkDay.for(date).update!(assignments: { @post.id.to_s => [ @first.id, @second.id ] })
    @group.set_staffs_on!(date, [ @first.id, @second.id ])
    RotationScheduleGenerator.new(@group, date:).call
  end

  def open_day(date)
    patch work_date_path, params: { date: date.iso8601 }
  end

  def message_for(date) = "済んだ日（#{date.month}月#{date.day}日）の配置・時間割は変えられません。見るだけです。"

  def slots_snapshot(date) = ScheduleSlot.where(work_date: date).order(:id).pluck(:id, :staff_id, :post_id, :slot_type, :start_time)

  test "配置から時間割まで作る: 済んだ日は断って帯で知らせ、配置も時間割も変えない" do
    plan_day!(@past)
    open_day(@past)
    before = slots_snapshot(@past)

    post daily_plan_rotation_url, headers: { "HTTP_REFERER" => rotation_url }
    assert_redirected_to rotation_url
    assert_equal message_for(@past), flash[:alert]
    assert_equal before, slots_snapshot(@past)
    assert_not ScheduleChangeLog.exists?(work_date: @past), "断った操作は変更の記録に残さない"
  end

  test "配置から時間割まで作る: 今日・明日はできる" do
    [ Date.current, Date.current + 1 ].each do |date|
      @post.post_activations.find_or_create_by!(active_date: date)
      [ @first, @second ].each { |staff| staff.work_histories.find_or_create_by!(work_date: date) }
      open_day(date)

      post daily_plan_rotation_url
      assert_redirected_to board_rotation_groups_url
      assert ScheduleSlot.where(work_date: date, rotation_group: @group).exists?, date.to_s
    end
  end

  test "この配置で時間割を作る・ローテーションごとの時間割を作る: 済んだ日は断る。今日はできる" do
    plan_day!(@past)
    open_day(@past)
    before = slots_snapshot(@past)

    post generate_by_code_rotation_groups_url
    assert_equal message_for(@past), flash[:alert]
    post generate_schedule_rotation_group_url(@group)
    assert_equal message_for(@past), flash[:alert]
    assert_equal before, slots_snapshot(@past)

    plan_day!(Date.current)
    open_day(Date.current)
    post generate_by_code_rotation_groups_url
    assert_redirected_to board_rotation_groups_url
    assert ScheduleSlot.where(work_date: Date.current).exists?
    post generate_schedule_rotation_group_url(@group)
    assert_match "1日の時間割を作成しました", flash[:notice]
  end

  test "配置の画面のドラッグ(名札の移動): 済んだ日は 422 と一言を返し、配置を変えない。今日はできる" do
    plan_day!(@past)
    open_day(@past)

    patch rotation_url, params: { staff_id: @first.id, from_id: @post.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :unprocessable_entity
    assert_equal message_for(@past), response.parsed_body["message"]
    assert_equal [ @first.id, @second.id ], WorkDay.for(@past).assignments[@post.id.to_s]

    plan_day!(Date.current)
    open_day(Date.current)
    patch rotation_url, params: { staff_id: @first.id, from_id: @post.id.to_s, to_id: "unassigned" }, as: :json
    assert_response :success
    assert_equal [ @second.id ], WorkDay.for(Date.current).assignments[@post.id.to_s]
  end

  test "名札の入れ替え・マスの変更・コマの担当の変更: 済んだ日のマスは 422。日付はそのマスの日付で見る" do
    plan_day!(@past)
    plan_day!(Date.current)
    # 開いている日は今日でも、済んだ日のマスは変えない
    open_day(Date.current)
    a, b = ScheduleSlot.where(work_date: @past).order(:start_time, :id).first(2)
    before = slots_snapshot(@past)

    patch swap_schedule_slot_url(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal message_for(@past), response.parsed_body["message"]
    patch change_schedule_slot_url(a), params: { to: "rest" }, as: :json
    assert_response :unprocessable_entity
    patch schedule_slot_url(a), params: { schedule_slot: { staff_id: @second.id } }, as: :json
    assert_response :unprocessable_entity
    assert_equal before, slots_snapshot(@past)
    assert_not ScheduleOverride.exists?(work_date: @past)

    # 今日のマスは変えられる
    today = ScheduleSlot.where(work_date: Date.current).order(:start_time, :id).first(2)
    patch swap_schedule_slot_url(today.first), params: { target_slot_id: today.second.id }, as: :json
    assert_response :success
  end

  test "2人の1日の丸ごと入れ替え: 済んだ日は 422。今日はできる" do
    plan_day!(@past)
    open_day(@past)
    before = slots_snapshot(@past)

    patch swap_staff_schedules_rotation_group_url(@group), params: { staff_a_id: @first.id, staff_b_id: @second.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal message_for(@past), response.parsed_body["message"]
    assert_equal before, slots_snapshot(@past)

    plan_day!(Date.current)
    open_day(Date.current)
    patch swap_staff_schedules_rotation_group_url(@group), params: { staff_a_id: @first.id, staff_b_id: @second.id }, as: :json
    assert_response :success
  end

  test "スタッフの追加: 済んだ日は、［追加する］(フォーム)なら帯で、ドラッグなら 422 で断る" do
    plan_day!(@past)
    late = Staff.create!(name: "済み遅番", employee_number: "closed-3")
    late.work_histories.create!(work_date: @past)
    open_day(@past)

    post add_staff_to_rotation_groups_url, params: { staff_id: late.id, rotation_group_id: @group.id, return_to: board_rotation_groups_path },
                                           headers: { "HTTP_REFERER" => staffs_url }
    assert_redirected_to staffs_url
    assert_equal message_for(@past), flash[:alert]

    post add_staff_rotation_group_url(@group), params: { staff_id: late.id }, as: :json
    assert_response :unprocessable_entity
    assert_not RotationGroupStaff.exists?(staff: late, work_date: @past)
    assert_not ScheduleSlot.exists?(staff: late, work_date: @past)
  end

  test "1コマの長さの変更: 済んだ日は断り、ローテーションの交代時間の例外も作らない" do
    plan_day!(@past)
    open_day(@past)

    assert_no_difference -> { RotationGroupTimeRule.count } do
      patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:30", slot_duration_minutes: 60 }
    end
    assert_equal message_for(@past), flash[:alert]
  end

  test "その日の配置場所の必要の切り替え(1カ所・ローテーションごと): 済んだ日は断る。明日はできる" do
    cycle = RotationGroup.create!(name: "済み巡回", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    east = Post.create!(name: "済み東口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    west = Post.create!(name: "済み西口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    open_day(@past)

    assert_no_difference -> { PostActivation.count } do
      post toggle_activation_post_url(@post), headers: { "HTTP_REFERER" => posts_url }
      assert_equal message_for(@past), flash[:alert]
      post toggle_group_activation_posts_url, params: { group_code: cycle.name }, headers: { "HTTP_REFERER" => posts_url }
      assert_equal message_for(@past), flash[:alert]
    end

    tomorrow = Date.current + 1
    open_day(tomorrow)
    post toggle_activation_post_url(@post)
    assert @post.post_activations.exists?(active_date: tomorrow)
    post toggle_group_activation_posts_url, params: { group_code: cycle.name }
    assert east.post_activations.exists?(active_date: tomorrow)
    assert west.post_activations.exists?(active_date: tomorrow)
  end

  test "ローテーションの編集(時刻・交代の間隔): 済んだ日を開いていれば設定だけ保存し、その日の時間割は作り直さない" do
    plan_day!(@past)
    open_day(@past)
    before = slots_snapshot(@past)

    patch rotation_group_url(@group), params: { rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 60 } }
    assert_equal 60, @group.reload.slot_duration_minutes
    assert_equal "「済み正門」の時間を更新しました。済んだ日（#{@past.month}月#{@past.day}日）の時間割は作り直していません。", flash[:notice]
    assert_equal before, slots_snapshot(@past)

    # 今日を開いていれば、今日の時間割に反映する
    plan_day!(Date.current)
    open_day(Date.current)
    patch rotation_group_url(@group), params: { rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30 } }
    assert_match "時間割に反映しました", flash[:notice]
    assert_equal 4, @group.slots_on(Date.current).distinct.count(:start_time), "30分交代で作り直す"
  end

  test "ローテーション(循環)の編集・ローテーション順: 済んだ日の時間割は作り直さない" do
    cycle = RotationGroup.create!(name: "済み巡回", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    east = Post.create!(name: "済み東口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    west = Post.create!(name: "済み西口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    cycle.post_ids = [ east.id, west.id ]
    [ east, west ].each { |post| post.post_activations.create!(active_date: @past) }
    staffs = 3.times.map { |i| Staff.create!(name: "巡回#{i}", employee_number: "cycle-#{i}").tap { |s| s.work_histories.create!(work_date: @past) } }
    cycle.set_staffs_on!(@past, staffs.map(&:id))
    RotationScheduleGenerator.new(cycle, date: @past).call
    open_day(@past)
    before = slots_snapshot(@past)

    patch rotation_group_url(cycle), params: { rotation_group: { name: cycle.name, start_time: "08:00", end_time: "10:00",
                                                                 slot_duration_minutes: 60, post_ids: [ east.id, west.id ] } }
    assert_equal 60, cycle.reload.slot_duration_minutes
    assert_match "済んだ日（#{@past.month}月#{@past.day}日）の時間割は作り直していません。", flash[:notice]

    patch update_sequence_rotation_group_url(cycle), params: { sequence_items: [ "post_#{west.id}", "rest", "post_#{east.id}" ] }
    assert_equal "ローテーション順を更新しました。済んだ日（#{@past.month}月#{@past.day}日）の時間割は作り直していません。", flash[:notice]
    assert_equal before, slots_snapshot(@past)
  end

  test "配置場所の編集: 済んだ日を開いたままローテーションから外しても、その日の時間割は消さない・作り直さない" do
    cycle = RotationGroup.create!(name: "済み巡回", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    east = Post.create!(name: "済み東口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    west = Post.create!(name: "済み西口", rotation_type: "multi_post", rotation_group_code: cycle.name)
    cycle.post_ids = [ east.id, west.id ]
    [ east, west ].each { |post| post.post_activations.create!(active_date: @past) }
    staffs = 3.times.map { |i| Staff.create!(name: "巡回#{i}", employee_number: "cycle-#{i}").tap { |s| s.work_histories.create!(work_date: @past) } }
    cycle.set_staffs_on!(@past, staffs.map(&:id))
    RotationScheduleGenerator.new(cycle, date: @past).call
    open_day(@past)
    before = slots_snapshot(@past)

    patch post_url(west), params: { post: { rotation_type: "single_post" } }
    assert_equal "single_post", west.reload.rotation_type
    assert_equal before, slots_snapshot(@past)
  end

  test "出勤登録: 済んだ日も出勤を付けたり外したりでき、時間割は作り直さない" do
    plan_day!(@past)
    late = Staff.create!(name: "済み遅番", employee_number: "closed-3")
    open_day(@past)
    before = slots_snapshot(@past)

    post toggle_attendance_staff_url(late), headers: { "HTTP_REFERER" => staffs_url }
    assert late.work_histories.exists?(work_date: @past)
    post toggle_attendance_staff_url(@first), headers: { "HTTP_REFERER" => staffs_url }
    assert_not @first.work_histories.exists?(work_date: @past)
    post attend_staffs_url, params: { staff_ids: [ @first.id ] }, headers: { "HTTP_REFERER" => staffs_url }
    assert @first.work_histories.exists?(work_date: @past)
    assert_equal before, slots_snapshot(@past)
  end

  test "出勤登録の画面: 済んだ日は、時間割に追加する案内も［配置から時間割まで作る］も出さず、短い知らせを出す" do
    plan_day!(@past)
    Staff.create!(name: "済み遅番", employee_number: "closed-3").work_histories.create!(work_date: @past)
    open_day(@past)

    get staffs_url(add: 1, return_to: board_rotation_groups_path)
    assert_response :success
    assert_select ".closed-day-note", text: /済んだ日は見るだけです/
    assert_select ".closed-day-note", text: /出勤の付け忘れは直せます/
    assert_select ".schedule-add", 0
    assert_select ".schedule-add-guide", 0
    assert_select ".schedule-add-alert", 0
    assert_select ".daily-plan-card", 0
    assert_select "form[action=?]", daily_plan_rotation_path, 0
    # 出勤のスイッチは出す
    assert_select "form[action=?]", toggle_attendance_staff_path(@first)
  end

  test "配置の画面: 済んだ日は作るボタン・必要の［編集］・ドラッグの取っ手を出さず、短い知らせを出す" do
    plan_day!(@past)
    open_day(@past)

    get rotation_url
    assert_response :success
    assert_select ".closed-day-note", text: "済んだ日は見るだけです"
    assert_select "form[action=?]", daily_plan_rotation_path, 0
    assert_select "form[action=?]", generate_by_code_rotation_groups_path, 0
    assert_select "#day-posts", 0
    assert_select "form[action=?]", toggle_activation_post_path(@post), 0
    assert_select "[data-controller~=drag]", 0
    assert_select ".grip", 0
    assert_select "[data-post-card='#{@post.id}']", text: /済み一郎/
    # 配置のあとに必要・出勤が変わっていても、済んだ日は「作り直しが必要」と出さない
    @post.post_activations.where(active_date: @past).destroy_all
    Post.create!(name: "済み裏口", rotation_type: "single_post").post_activations.create!(active_date: @past)
    get rotation_url
    assert_select ".step-count", text: "作り直しが必要", count: 0
    assert_select ".alert-warning", text: /もう一度押してください/, count: 0

    # 今日は今までどおり
    plan_day!(Date.current)
    open_day(Date.current)
    get rotation_url
    assert_select ".closed-day-note", 0
    assert_select "form[action=?]", generate_by_code_rotation_groups_path
    assert_select "[data-controller~=drag]"
  end

  test "時間割の画面: 済んだ日は［編集する］・［スタッフを追加する］を出さず、「見る」のまま固定する" do
    plan_day!(@past)
    Staff.create!(name: "済み遅番", employee_number: "closed-3").work_histories.create!(work_date: @past)
    open_day(@past)

    [ board_rotation_groups_path, board_rotation_groups_path(view: "place"), rotation_group_path(@group) ].each do |path|
      get path
      assert_response :success
      assert_select ".closed-day-note", { text: "済んだ日は見るだけです" }, path
      assert_select ".schedule-page.is-viewing[data-closed-day]", 1, path
      assert_select "[data-controller~=schedule-edit]", 0, path
      assert_select ".schedule-edit-toggle", 0, path
      assert_select "a.add-staff-button", 0, path
      assert_select "#unassigned-pool", 0, path
      assert_no_match "［編集する］", css_select(".page-header, .onboarding-hint").map(&:text).join, path
    end

    plan_day!(Date.current)
    Staff.create!(name: "今日の遅番", employee_number: "closed-4").work_histories.create!(work_date: Date.current)
    open_day(Date.current)
    get board_rotation_groups_path
    assert_select ".closed-day-note", 0
    assert_select ".schedule-page[data-controller~=schedule-edit]", 1
    assert_select ".schedule-edit-toggle"
    assert_select "a.add-staff-button"
  end

  test "配置場所の画面: 済んだ日の必要は、押せない札で出す" do
    @post.post_activations.create!(active_date: @past)
    open_day(@past)

    get posts_url
    assert_response :success
    assert_select ".closed-day-note", text: /済んだ日は見るだけです/
    assert_select "form.day-switch-form", 0
    assert_select ".day-switch-readonly.day-switch-on", 1
  end

  test "夜勤: 22:00〜翌6:00 の夜勤の日は、翌朝6:00 までは時間割を直せ、6:00 を過ぎたら断る" do
    travel_to Time.zone.local(2026, 11, 14, 2, 0)
    night_date = Date.new(2026, 11, 13)
    @group.update!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    plan_day!(night_date)
    # 夜勤の最中に開くと、前の日(夜勤の日)が作業日になる(ApplicationController#follow_running_night_shift)
    get board_rotation_groups_url
    assert_select ".work-date-current", text: /11月13日/
    assert_select ".closed-day-note", 0
    assert_select ".schedule-edit-toggle"

    a, b = ScheduleSlot.where(work_date: night_date).order(:id).first(2)
    patch swap_schedule_slot_url(a), params: { target_slot_id: b.id }, as: :json
    assert_response :success

    travel_to Time.zone.local(2026, 11, 14, 6, 1)
    patch swap_schedule_slot_url(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal message_for(night_date), response.parsed_body["message"]
  end
end
