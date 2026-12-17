require "test_helper"

# 勤務を分けた現場のローテーションの時間は、1日全体で見せる(RotationGroup#day_hours_label。2026-12-17)
class RotationGroupDayHoursTest < ActiveSupport::TestCase
  setup do
    @site = sites(:one)
  end

  def shift!(from, to, position)
    SiteShift.create!(site: @site, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), position:)
  end

  def copy!(shift, name = "正門・受付", site: @site)
    RotationGroup.unscoped.create!(site:, site_shift: shift, name:, rotation_type: "multi_post",
                                   start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30)
  end

  test "分けていない現場は今までどおりの時刻" do
    group = RotationGroup.unscoped.create!(site: @site, name: "正門・受付", rotation_type: "multi_post",
                                           start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30)
    assert_equal "08:00〜17:00", group.day_hours_label
  end

  test "早番・遅番の写しは、1日の始まり〜終わりと勤務ごとの時刻を勤務の並び順で出す" do
    early = shift!("09:30", "15:00", 0)
    late = shift!("15:00", "20:00", 1)
    late_copy = copy!(late)
    early_copy = copy!(early)

    expected = "09:30〜20:00（早番 09:30〜15:00・遅番 15:00〜20:00）"
    assert_equal expected, early_copy.day_hours_label
    assert_equal expected, late_copy.day_hours_label
    assert_equal "09:30〜15:00", early_copy.hours_label, "写しそのものの時刻は勤務の時刻のまま"
  end

  test "写しの無い勤務は出さない" do
    early = shift!("09:30", "15:00", 0)
    shift!("15:00", "20:00", 1)
    assert_equal "09:30〜15:00（早番）", copy!(early).day_hours_label
  end

  test "夜勤は翌日の時刻で書く" do
    day = shift!("08:00", "17:00", 0)
    night = shift!("17:00", "08:00", 1)
    copy!(day)
    assert_equal "08:00〜翌08:00（日勤 08:00〜17:00・夜勤 17:00〜翌08:00）", copy!(night).day_hours_label
  end

  test "ほかの現場の同じ名前の写しは数えない" do
    early = shift!("09:30", "15:00", 0)
    shift!("15:00", "20:00", 1)
    other_site = sites(:two)
    other_shift = SiteShift.create!(site: other_site, start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    copy!(other_shift, site: other_site)
    assert_equal "09:30〜15:00（早番）", copy!(early).day_hours_label
  end
end
