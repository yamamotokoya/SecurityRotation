require "test_helper"
require "csv"

# 夜勤(日をまたぐ班)の時刻の書き方。日をまたいだ時刻は「翌02:00」と書き、翌日のコマは後ろに並ぶ
# (決まりは ShiftClock の先頭)
class NightShiftScreensTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    @date = Date.current
    @night = RotationGroup.create!(name: "夜勤ゲート", rotation_type: "single_post", start_time: Time.zone.parse("22:00"),
                                   end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    @post = Post.create!(name: "夜間通用口", required_count: 1, rotation_type: "single_post")
    @night.posts << @post
    @first = Staff.create!(name: "夜勤一郎")
    @second = Staff.create!(name: "夜勤二郎")
    @night.set_staffs_on!(@date, [ @first.id, @second.id ])
    RotationScheduleGenerator.new(@night, date: @date).call
  end

  test "時間割の画面: 勤務時間は「22:00〜翌06:00」、コマは 22:00 から翌05:00 の順に「翌」を付けて出る" do
    sign_in_as users(:one)
    get rotation_group_url(@night)
    assert_response :success

    assert_select "#rotation-board-#{@night.id} .meta-badges", text: /22:00〜翌06:00/
    starts = css_select("#rotation-board-#{@night.id} .time-row-label .time-start").map { |e| e.text.strip }
    assert_equal %w[22:00 23:00 翌00:00 翌01:00 翌02:00 翌03:00 翌04:00 翌05:00], starts
    assert_equal "翌06:00", css_select("#rotation-board-#{@night.id} .time-row-label .time-end").last.text.strip
    # 交代時間の入力は、0時をまたぐコマも60分のまま
    assert_select "#rotation-board-#{@night.id} input[name=slot_duration_minutes][value='60']", count: 8
  end

  test "仮眠: 翌2:00 のコマだけ180分にすると、翌02:00〜翌05:00 の長いコマになる" do
    sign_in_as users(:one)
    patch update_time_slot_rotation_group_url(@night), params: { start_time: "翌02:00", slot_duration_minutes: 180 }

    assert_match "翌02:00〜のコマを180分交代に変更し", flash[:notice]
    labels = @night.slots_on(@date).includes(:rotation_group).map(&:time_range_label).uniq.sort
    assert_includes labels, "翌02:00〜翌05:00"
    assert_includes labels, "翌05:00〜翌06:00"
    assert_equal 6, labels.size
  end

  test "日をまたいだコマの例外配置は「翌02:00〜のコマ」と出る" do
    sign_in_as users(:one)
    patch set_staff_override_rotation_group_url(@night), params: { staff_id: @first.id, start_time: "翌02:00", post_id: "rest" }

    assert_equal "翌02:00〜のコマを例外の休憩に変更しました。", flash[:notice]
    assert @night.slots_on(@date).find_by!(staff: @first, start_time: Time.zone.parse("02:00"), next_day: true).rest?
    assert @night.overrides_on(@date).find_by!(staff: @first).next_day, "例外配置にも翌日の印が残る"
  end

  test "共有リンク: 全員の表も、自分の1日の流れも、翌日のコマは「翌」を付けて後ろに並ぶ" do
    ScheduleSlot.where.not(rotation_group: @night).delete_all # ほかの班(fixture)のコマは除いて見る
    sign_in_as users(:one)
    post share_link_path
    sign_out
    token = WorkDay.find_by!(date: @date).share_token

    get shared_schedule_path(token)
    rows = css_select(".shared-time").map { |e| e.text.strip }
    assert_equal "22:00〜23:00", rows.first
    assert_equal "23:00〜翌00:00", rows.second
    assert_equal "翌05:00〜翌06:00", rows.last

    get shared_schedule_path(token, staff_id: @first.id)
    times = css_select(".shared-timeline-time").map { |e| e.text.strip }
    assert_equal %w[22:00〜23:00 23:00〜翌00:00 翌00:00〜翌01:00], times.first(3)
    assert_equal "翌05:00〜翌06:00", times.last
  end

  test "記録の画面: 「翌日」の時間を選ぶと、日をまたいだコマに入っていた人が引ける" do
    date = @date - 2
    night = record_group("夜勤の記録", start_at: "22:00", end_at: "06:00")
    record_slot(night, @first, "02:00", "03:00", date:, post: @post, next_day: true)
    ScheduleRecorder.new(sites(:one)).record!(date)
    sign_in_as users(:one)

    get records_path(date:, time: "02:30", next_day: "1")
    assert_response :success
    assert_select "h2.card-title", text: "翌02:30に入っていた人"
    assert_select ".record-focus td", text: "翌02:00〜翌03:00"
    assert_select ".record-focus td", text: "夜勤一郎"
    assert_select "select[name=next_day] option", text: "翌日（夜勤）"

    get records_path(date:, time: "02:30")
    assert_match "この時間に入っていた人はいません", response.body
  end

  test "CSV: 開始・終了は「翌02:00」、最後の開始日時・終了日時は Excel が読める実際の日時" do
    travel_to Time.zone.local(2026, 11, 12, 20, 0)
    organizations(:one).update!(plan: "corporate")
    date = Date.new(2026, 11, 3)
    night = record_group("夜勤CSV", start_at: "22:00", end_at: "06:00")
    record_slot(night, @first, "23:30", "00:30", date:, post: @post)
    record_slot(night, @first, "02:00", "03:00", date:, type: :rest, next_day: true)
    sign_in_as users(:one)

    get record_export_path(kind: "schedule", from: "2026-11-03", to: "2026-11-03")
    rows = CSV.parse(response.body.delete_prefix("﻿")).drop(1).select { |r| r[3] == "夜勤CSV" }

    assert_equal [
      [ "2026/11/03", "23:30", "翌00:30", "2026/11/03 23:30", "2026/11/04 00:30" ],
      [ "2026/11/03", "翌02:00", "翌03:00", "2026/11/04 02:00", "2026/11/04 03:00" ]
    ], rows.map { |r| r.values_at(0, 4, 5, 10, 11) }
  end

  test "自動配置画面: 昼の班と夜勤の班が同じ日にあっても、それぞれの休憩の見込みが出る" do
    # ローテーションの中だけで回す現場として確かめる(標準の現場全体では、刻みのそろう所どうしで1つの見込みになる)
    Site.update_all(shared_relief: false)
    day_post = Post.create!(name: "昼の正門", rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    @post.post_activations.create!(active_date: @date)
    staffs = 4.times.map { |i| Staff.create!(name: "見込み#{i + 1}").tap { |s| s.work_histories.create!(work_date: @date) } }
    WorkDay.for(@date).update!(assignments: { day_post.id.to_s => staffs[0..1].map(&:id), @post.id.to_s => staffs[2..3].map(&:id) })
    sign_in_as users(:one)

    get rotation_url
    assert_response :success
    assert_select "[data-post-card='#{day_post.id}'] .rest-forecast", text: /約50%（2人・必要人数1人）/
    assert_select "[data-post-card='#{@post.id}'] .rest-forecast", text: /約50%（2人・必要人数1人）/
  end

  test "夜勤の最中(暦の翌朝)に開くと、前の日を既定の作業日にして1行知らせ、「今日に切り替える」で今日に戻せる" do
    @night.add_staff_on!(Date.new(2026, 11, 13), @first)
    travel_to Time.zone.local(2026, 11, 14, 2, 0)
    sign_in_as users(:one)

    get board_rotation_groups_url
    assert_select ".work-date-current", text: /11月13日/
    assert_select ".work-date-night-note p", text: "いま動いている夜勤（11月13日の分）を表示しています。"
    assert_select ".work-date-night-note button", text: "今日（11月14日）に切り替える"

    patch work_date_path, params: { shift: "today" }
    get board_rotation_groups_url
    assert_select ".work-date-current", text: /11月14日/
    assert_select ".work-date-night-note", count: 0
  end

  test "5:55 に前の日の夜勤の出勤画面を開き、6:01 に出勤を押しても、開いた画面の日(前の日)に入る" do
    @night.add_staff_on!(Date.new(2026, 11, 13), @first)
    staff = Staff.create!(name: "あとから出勤")
    travel_to Time.zone.local(2026, 11, 14, 5, 55)
    sign_in_as users(:one)
    get staffs_url
    assert_select ".work-date-current", text: /11月13日/

    travel_to Time.zone.local(2026, 11, 14, 6, 1)
    post toggle_attendance_staff_url(staff)
    assert staff.work_histories.exists?(work_date: Date.new(2026, 11, 13)), "前の日の出勤になる"
    assert_not staff.work_histories.exists?(work_date: Date.new(2026, 11, 14))

    # 夜勤が終わってから画面を開き直すと、今日に戻る
    get staffs_url
    assert_select ".work-date-current", text: /11月14日/
    assert_select ".work-date-night-note", count: 0
  end

  test "当務(9:00〜翌9:00)の班があっても、前の日に動いていなければ、朝7:30 は今日のまま" do
    RotationGroup.create!(name: "当務", rotation_type: "single_post", start_time: Time.zone.parse("09:00"),
                          end_time: Time.zone.parse("09:00"), slot_duration_minutes: 60)
    @night.update_columns(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("17:00"))
    travel_to Time.zone.local(2026, 11, 14, 7, 30)
    sign_in_as users(:one)

    get staffs_url
    assert_select ".work-date-current", text: /11月14日/
    assert_select ".work-date-night-note", count: 0
  end

  test "時間割の画面に、次の日の時間割と同じ人の時間が重なる知らせが出る(夜勤の人を次の日の早朝にも入れたとき)" do
    early = RotationGroup.create!(name: "早朝班", rotation_type: "single_post", start_time: Time.zone.parse("05:00"),
                                  end_time: Time.zone.parse("09:00"), slot_duration_minutes: 60)
    record_slot(early, @first, "05:00", "06:00", date: @date + 1)
    sign_in_as users(:one)

    get rotation_group_url(@night)
    assert_select "#rotation-board-#{@night.id} .rest-warning", text: /夜勤一郎さんは、次の日（.*）の時間割（05:00〜06:00）と時間が重なっています/
  end
end
