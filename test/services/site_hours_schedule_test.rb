require "test_helper"

# 出勤した人は、ほかの班が受け持たない時間なら、現場の始業〜終業まで時間割に残す(作り手の決め 2026-12-11 案2・案D。
# RotationGroup#schedule_window)。配置場所に入っていない時間は休憩・待機。
# 早番・遅番のように班を勤務の区切りに使う現場では、ほかのローテーション・一日中の交代ありの配置の班がいる側へは広げない。
# 本番で: 現場は 10:00〜17:00、配置A(交代あり)の班の終業が 16:30 のまま(前の日から使っている現場)で、
# 配置B(交代なし 16:00〜16:30)・配置C(交代なし 16:30〜17:00)・出勤2人・30分交代。時間割が 16:30 で切れ、配置Cが空いた
class SiteHoursScheduleTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: false)
    Current.site = sites(:one).reload
  end

  def place(name, type: "single_post", from: nil, to: nil, code: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count)
    @staffs = (1..count).map { |i| Staff.create!(name: "出勤#{i}").tap { |s| s.work_histories.create!(work_date: @date) } }
  end

  def plan!
    result = DailyPlanBuilder.new(date: @date).call
    assert_equal :created, result.status
    result
  end

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :staff).to_a
  def half_hours(from, to) = (ShiftClock.minutes(from)...ShiftClock.minutes(to)).step(30).to_a

  def assert_covered(post, from, to)
    half_hours(from, to).each do |m|
      count = slots.count { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= m && m < slot.end_minute }
      assert_equal 1, count, "#{post.name} の #{ShiftClock.label(m)} に #{count}人"
    end
  end

  def assert_no_double_booking
    slots.group_by(&:staff_id).each_value do |list|
      list.sort_by(&:start_minute).each_cons(2) do |a, b|
        assert_operator a.end_minute, :<=, b.start_minute, "#{a.staff.name} が #{ShiftClock.label(b.start_minute)} に二重"
      end
    end
  end

  def assert_everyone_whole_day(from = "10:00", to = "17:00", staffs: @staffs)
    staffs.each do |staff|
      mine = slots.select { |slot| slot.staff_id == staff.id }
      half_hours(from, to).each do |m|
        assert mine.any? { |slot| slot.start_minute <= m && m < slot.end_minute }, "#{staff.name} の #{ShiftClock.label(m)} が無い"
      end
    end
  end

  def labels(group) = RotationScheduleGenerator.new(group, date: @date).time_slots.map { |a, b| "#{a.strftime('%H:%M')}-#{b.strftime('%H:%M')}" }

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: 配置Aの班の終業が16:30でも、2人とも17:00まで時間割に残り、16:30〜17:00 は配置Cに1人・もう1人は休憩" do
      sites(:one).update!(shared_relief: shared)
      a = place("配置A", from: "10:00", to: "16:30")
      b = place("配置B", type: "fixed", from: "16:00", to: "16:30")
      c = place("配置C", type: "fixed", from: "16:30", to: "17:00")
      attend(2)
      RotationGroup.for_post!(a).update!(end_time: "16:30")
      assert c.open_on?(@date), "16:30〜17:00 も現場の終業までなので、休憩の人が入る"
      result = plan!

      assert_nil result.shortage
      assert_covered(a, "10:00", "16:30")
      assert_covered(b, "16:00", "16:30")
      assert_covered(c, "16:30", "17:00")
      assert_no_double_booking
      assert_everyone_whole_day
      assert_equal ShiftClock.minutes("17:00"), slots.map(&:end_minute).max
      late = slots.select { |slot| slot.start_minute == ShiftClock.minutes("16:30") }
      assert_equal 1, late.count(&:rest?), "16:30〜17:00 は配置Cに1人・もう1人は休憩"
      assert_empty OpenPostFiller.gaps(@date)
    end

    test "#{label}: 配置Aが一日中なら、班の終業が16:30でも 16:30〜17:00 は配置Aに1人・配置Cに1人" do
      sites(:one).update!(shared_relief: shared)
      a = place("配置A")
      b = place("配置B", type: "fixed", from: "16:00", to: "16:30")
      c = place("配置C", type: "fixed", from: "16:30", to: "17:00")
      attend(2)
      RotationGroup.for_post!(a).update!(end_time: "16:30")
      plan!

      assert_covered(a, "10:00", "17:00")
      assert_covered(b, "16:00", "16:30")
      assert_covered(c, "16:30", "17:00")
      assert_no_double_booking
      assert_everyone_whole_day
    end
  end

  test "班の始業が現場より遅くても、現場の始業からコマを作る" do
    a = place("配置A")
    group = RotationGroup.for_post!(a)
    group.update!(start_time: "12:00", end_time: "17:00")
    assert_equal "10:00-10:30", labels(group).first
    assert_equal "16:30-17:00", labels(group).last
  end

  test "班の終業が現場より遅いときは、班の終業までコマを作る(現場の時間より長い勤務は消さない)" do
    a = place("配置A")
    group = RotationGroup.for_post!(a)
    group.update!(start_time: "09:00", end_time: "18:00")
    assert_equal "09:00-09:30", labels(group).first
    assert_equal "17:30-18:00", labels(group).last
  end

  test "時間帯ごとのコマの決まりは、広げた時間にも今までどおり効く(終了時刻なしの決まりは現場の終業まで)" do
    a = place("配置A")
    group = RotationGroup.for_post!(a)
    group.update!(start_time: "10:00", end_time: "16:00")
    group.rotation_group_time_rules.create!(start_time: Time.zone.parse("12:00"), end_time: Time.zone.parse("13:00"), slot_duration_minutes: 60)
    group.rotation_group_time_rules.create!(start_time: Time.zone.parse("16:00"), end_time: nil, slot_duration_minutes: 60)
    assert_includes labels(group), "12:00-13:00"
    assert_equal "16:00-17:00", labels(group).last
  end

  test "遅れて来た人は、来た時刻から現場の終業まで時間割に入る" do
    a = place("配置A")
    attend(2)
    RotationGroup.for_post!(a).update!(end_time: "16:00")
    plan!
    group = RotationGroup.find_by!(name: "配置A")
    newcomer = Staff.create!(name: "遅番").tap { |s| s.work_histories.create!(work_date: @date) }
    group.add_staff_on!(@date, newcomer, arrival_minute: ShiftClock.minutes("13:00"))
    assert RotationScheduleGenerator.new(group, date: @date, from_minute: ShiftClock.minutes("13:00")).call

    assert slots.none? { |slot| slot.staff_id == newcomer.id && slot.start_minute < ShiftClock.minutes("13:00") }
    assert_everyone_whole_day("13:00", "17:00", staffs: [ newcomer ])
    assert_everyone_whole_day
    assert_no_double_booking
  end

  test "現場の時間と重ならない班(昼の現場の夜勤)は、今までどおり班の時刻でコマを作る" do
    a = place("夜間巡回")
    group = RotationGroup.for_post!(a)
    group.update!(start_time: "22:00", end_time: "06:00")
    assert_equal "22:00-22:30", labels(group).first
    assert_equal "05:30-06:00", labels(group).last
  end

  test "始業・終業を決めていない現場は、今までどおり班の時刻でコマを作る" do
    sites(:one).update!(start_time: nil, end_time: nil)
    Current.site = sites(:one).reload
    a = place("配置A")
    group = RotationGroup.for_post!(a)
    group.update!(start_time: "12:00", end_time: "15:00")
    assert_equal "12:00-12:30", labels(group).first
    assert_equal "14:30-15:00", labels(group).last
  end

  test "休憩の見込みも、班の終業が16:30でも短い配置Cに専用の人を取らない答えになる" do
    a = place("配置A", from: "10:00", to: "16:30")
    b = place("配置B", type: "fixed", from: "16:00", to: "16:30")
    c = place("配置C", type: "fixed", from: "16:30", to: "17:00")
    attend(2)
    RotationGroup.for_post!(a).update!(end_time: "16:30")
    posts = [ a, b, c ]
    result = StaffAllocator.new(posts:, staffs: @staffs, date: @date).call
    assert_empty result.assignments[c.id.to_s]
    assert_nil DailyPlanBuilder.staff_shortage(posts, 2)
    forecast = RestForecast.new(posts, @staffs, result.assignments, date: @date)
    assert forecast.open_post?(c)
    assert_equal 2, forecast.for_post(a).people
  end
  def rotation(name, from, to, *posts)
    posts.each { |post_name| place(post_name, type: "multi_post", code: name) }
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse(from), end_time: Time.zone.parse(to), slot_duration_minutes: 30)
  end

  test "早番 9:00〜13:00・遅番 13:00〜18:00 のローテーションは、現場が 9:00〜18:00 でもどちらも広げない(勤務の区切り)" do
    sites(:one).update!(start_time: "09:00", end_time: "18:00")
    early = rotation("早番", "09:00", "13:00", "入口", "受付")
    late = rotation("遅番", "13:00", "18:00", "出口", "売場")
    assert_equal [ "09:00-09:30", "12:30-13:00" ], labels(early).values_at(0, -1)
    assert_equal [ "13:00-13:30", "17:30-18:00" ], labels(late).values_at(0, -1)
  end

  test "早番 9:00〜13:00・遅番 14:00〜18:00 のあいだの隙間は、どちらにも付けない" do
    sites(:one).update!(start_time: "09:00", end_time: "18:00")
    early = rotation("早番", "09:00", "13:00", "入口", "受付")
    late = rotation("遅番", "14:00", "18:00", "出口", "売場")
    assert_equal "12:30-13:00", labels(early).last
    assert_equal "14:00-14:30", labels(late).first
  end

  test "その日に使わないローテーションは、勤務の区切りに数えない" do
    sites(:one).update!(start_time: "09:00", end_time: "18:00")
    early = rotation("早番", "09:00", "13:00", "入口", "受付")
    rotation("遅番", "13:00", "18:00", "出口", "売場")
    PostActivation.joins(:post).where(posts: { rotation_group_code: "遅番" }).delete_all
    assert_equal "17:30-18:00", labels(early).last
  end

  test "一日中の交代ありの配置の班は勤務の区切りに数え、その側へは広げない" do
    a = place("配置A")
    RotationGroup.for_post!(a).update!(start_time: "10:00", end_time: "13:00")
    b = place("配置B")
    group = RotationGroup.for_post!(b)
    group.update!(start_time: "13:00", end_time: "17:00")
    assert_equal "12:30-13:00", labels(RotationGroup.find_by!(name: "配置A")).last
    assert_equal "13:00-13:30", labels(group).first
  end

  test "交代なしの配置・必要な時間のある配置場所の班は勤務の区切りに数えない(配置Aの班は現場の終業まで広げる)" do
    a = place("配置A", from: "10:00", to: "16:30")
    d = place("配置D", from: "16:30", to: "17:00")
    e = place("配置E", type: "fixed")
    RotationGroup.for_post!(a).update!(end_time: "16:30")
    RotationGroup.for_post!(d).update!(start_time: "16:30", end_time: "17:00")
    RotationGroup.for_post!(e).update!(start_time: "16:30", end_time: "17:00")
    assert_equal "16:30-17:00", labels(RotationGroup.find_by!(name: "配置A")).last
  end
end
