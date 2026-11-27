require "test_helper"

# 済んだ日(見るだけの日)の見分け(WorkDay.closed? の先頭)。日本時間の勤務日で見て、
# 夜勤(22:00〜翌6:00 など)の日は、翌朝その夜勤が終わるまではまだ済んでいない
class WorkDayClosedTest < ActiveSupport::TestCase
  setup do
    @night = RotationGroup.create!(name: "夜勤ゲート", rotation_type: "single_post", start_time: Time.zone.parse("22:00"),
                                   end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    @post = Post.create!(name: "夜間通用口", required_count: 1, rotation_type: "single_post")
    @night.posts << @post
    @staff = Staff.create!(name: "夜勤一郎")
    @date = Date.new(2026, 11, 13)
  end

  def night_schedule!
    @night.set_staffs_on!(@date, [ @staff.id ])
    RotationScheduleGenerator.new(@night, date: @date).call
  end

  test "今日・明日以降は済んでいない。おととい以前は済んでいる" do
    now = Time.zone.local(2026, 11, 14, 10, 0)
    assert_not WorkDay.closed?(Date.new(2026, 11, 14), now:)
    assert_not WorkDay.closed?(Date.new(2026, 11, 15), now:)
    assert WorkDay.closed?(Date.new(2026, 11, 12), now:)
    assert WorkDay.closed?(Date.new(2026, 10, 1), now:)
  end

  test "夜勤の無い昨日は、日付が変わったら(日本時間の0時から)済んでいる" do
    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 0, 0))
    assert_not WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 13, 23, 59))
  end

  test "22:00〜翌6:00 の夜勤の日は、翌朝の6:00 まではまだ済んでいない" do
    night_schedule!

    assert_not WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 2, 0))
    assert_not WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 5, 59))
    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 6, 0))
    # おとといの夜勤は、今日にはもう続かない
    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 15, 2, 0))
  end

  test "夜勤のメンバーだけ決めて、まだ時間割を作っていない日も、夜勤の終わりまでは済んでいない" do
    @night.add_staff_on!(@date, @staff)

    assert_not WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 3, 0))
    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 6, 0))
  end

  test "作ったあとでローテーションを昼の時刻に変えても、翌朝まである夜勤のコマの終わりまでは済んでいない" do
    night_schedule!
    @night.update_columns(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("17:00"))

    assert_not WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 5, 30))
    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 6, 0))
  end

  test "ほかの現場の夜勤は、この現場の済んだ日の見分けに入れない" do
    night_schedule!
    Current.site = sites(:two)

    assert WorkDay.closed?(@date, now: Time.zone.local(2026, 11, 14, 2, 0))
  end

  test "断るときの一言は、済んだ日の日付を入れる" do
    assert_equal "済んだ日（11月13日）の配置・時間割は変えられません。見るだけです。", WorkDay.closed_message(@date)
  end
end
