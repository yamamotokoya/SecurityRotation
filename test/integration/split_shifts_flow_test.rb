require "test_helper"

# 勤務を分けた現場を、利用者の流れで通して確かめる(作業4。2026-12-11 qa-tester)。
# 画面ごとの細かい所は test/controllers/split_shift_screens_test.rb。ここは、夜勤と翌朝の勤務・勤務のタブと名札の入れ替え
class SplitShiftsFlowTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @site.update!(start_time: Time.zone.parse("07:00"), end_time: Time.zone.parse("22:00"))
    WorkHistory.unscoped.delete_all
    ScheduleSlot.unscoped.delete_all
  end

  def make_shift(from, to, position)
    Current.set(site: @site) do
      SiteShift.create!(site: @site, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), position:)
    end
  end

  def attend(staff, shift, date)
    Current.set(site: @site) { staff.attend_on!(date, shift) }
  end

  test "前の日の夜勤が翌朝まで続く人は、翌朝の早番に入れない。夜勤が早番の始まりで終わるなら入れる" do
    early = make_shift("07:00", "15:00", 0)
    late = make_shift("14:00", "22:00", 1)
    night = make_shift("22:00", "08:00", 2)
    today = Date.current

    assert attend(staffs(:one), night, today), "夜勤は始まった日の出勤"
    assert_equal today, WorkHistory.unscoped.find_by(staff: staffs(:one), site_shift: night).work_date

    assert_not attend(staffs(:one), early, today + 1), "翌朝07:00〜の早番は、08:00まで続く夜勤と重なる"
    assert_match "時間が重なる勤務には入れられません", staffs(:one).errors[:base].join

    night.update!(end_time: Time.zone.parse("07:00"))
    staffs(:one).errors.clear
    ok = attend(staffs(:one), early, today + 1)
    assert ok, "夜勤が07:00に終わるなら、翌朝07:00〜の早番には入れる: #{staffs(:one).errors.full_messages.join}"
    assert_not attend(staffs(:one), late, today + 1), "同じ日の早番(〜15:00)と遅番(14:00〜)は重なる"
  end

  test "名札の入れ替えは、いま見ている勤務の名札の配置だけを変える" do
    early = make_shift("07:00", "15:00", 0)
    late = make_shift("14:00", "22:00", 1)
    date = Date.current
    attend(staffs(:one), early, date)
    attend(staffs(:two), early, date)
    early_row, late_row = Current.set(site: @site) do
      [ early, late ].map do |shift|
        WorkDay.unscoped.create!(site: @site, site_shift: shift, date:,
                                 assignments: { posts(:one).id.to_s => [], posts(:two).id.to_s => [] })
      end
    end
    early_row.update!(assignments: { posts(:one).id.to_s => [ staffs(:one).id ], posts(:two).id.to_s => [ staffs(:two).id ] })

    sign_in_as users(:one)
    get rotation_path(shift: early.id)
    assert_response :success
    patch rotation_path, params: { slot_id: staffs(:one).id, staff_id: staffs(:one).id, target_slot_id: staffs(:two).id,
                                   from_id: posts(:one).id.to_s, to_id: posts(:two).id.to_s, cascade: true }, as: :json
    assert_response :success

    assert_equal [ staffs(:two).id ], early_row.reload.assignments[posts(:one).id.to_s].map(&:to_i)
    assert_equal [ staffs(:one).id ], early_row.assignments[posts(:two).id.to_s].map(&:to_i)
    assert_equal [], late_row.reload.assignments.values.flatten, "遅番の名札の配置は変わらない"
  end

  # 別のタブで勤務を切り替えたあとでも、送られた勤務(?shift=)の行に書く(ShiftScoped はパラメータを先に見る)。
  # 2026-12-11 の確かめ: 画面の名札のドラッグ(drag_controller.js)は今は shift を送っていないため、
  # 別のタブで勤務を切り替えたあとにドラッグすると、セッションの勤務の行に書かれる(統括役に報告済み)
  test "名札の入れ替えに勤務を付けて送れば、別のタブで勤務を切り替えたあとでも、その勤務の行に入る" do
    early = make_shift("07:00", "15:00", 0)
    late = make_shift("14:00", "22:00", 1)
    date = Date.current
    attend(staffs(:one), early, date)
    attend(staffs(:two), early, date)
    early_row, late_row = Current.set(site: @site) do
      [ early, late ].map { |shift| WorkDay.unscoped.create!(site: @site, site_shift: shift, date:, assignments: {}) }
    end
    early_row.update!(assignments: { posts(:one).id.to_s => [ staffs(:one).id ], posts(:two).id.to_s => [ staffs(:two).id ] })

    sign_in_as users(:one)
    get rotation_path(shift: early.id)
    get rotation_path(shift: late.id) # 別のタブで遅番を開いた
    patch rotation_path, params: { slot_id: staffs(:one).id, staff_id: staffs(:one).id, target_slot_id: staffs(:two).id,
                                   from_id: posts(:one).id.to_s, to_id: posts(:two).id.to_s, cascade: true, shift: early.id }, as: :json

    assert_equal [], late_row.reload.assignments.values.flatten, "遅番の行に早番の人が入らない"
    assert_equal [ staffs(:one).id ], early_row.reload.assignments[posts(:two).id.to_s].map(&:to_i)
  end
end
