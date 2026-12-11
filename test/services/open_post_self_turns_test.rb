require "test_helper"

# 交代ありの配置(どのローテーションにも組み込まない)に必要な時間があるとき(作り手の決め 2026-12-11。Post の先頭の「必要な時間」の (B))。
# 本番で: 配置a(交代あり 10:00〜17:00)・配置b(交代なし 16:30〜17:00)に2人で、ローテーションが無いため
# 配置aに1日中だれも入らず、配置bの人でない方の出勤者が時間割から消えていた。
# 休憩中の人を出せる配置場所(ローテーション・一日中の交代ありの配置)が無い日は、その配置場所を一日中の交代ありの配置と
# 同じに、出勤した人で交代して回す(必要な時間の外は休憩)。ローテーションがある日は今までどおり休憩中の人が入る。
class OpenPostSelfTurnsTest < ActiveSupport::TestCase
  def setup_site(shared: false, from: "10:00", to: "17:00")
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: from, end_time: to, shared_relief: shared)
    Current.site = sites(:one).reload
  end

  def place(name, type: "single_post", code: nil, from: nil, to: nil)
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

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :rotation_group).to_a

  def half_hours(from, to) = (ShiftClock.minutes(from)...ShiftClock.minutes(to)).step(30).to_a

  # その配置場所に、from〜to のどの30分も1人ずつ入っている
  def assert_covered(post, from, to)
    half_hours(from, to).each do |m|
      count = slots.count { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= m && m < slot.end_minute }
      assert_equal 1, count, "#{post.name} の #{ShiftClock.label(m)} に #{count}人"
    end
  end

  def assert_no_double_booking
    slots.group_by(&:staff_id).each do |_, list|
      list.sort_by(&:start_minute).each_cons(2) do |a, b|
        assert_operator a.end_minute, :<=, b.start_minute, "#{a.staff.name} が #{ShiftClock.label(b.start_minute)} に二重"
      end
    end
  end

  # 出勤した人はだれも時間割から消えない
  def assert_everyone_scheduled
    @staffs.each { |staff| assert slots.any? { |slot| slot.staff_id == staff.id }, "#{staff.name} が時間割にいない" }
  end

  def rest_minutes(staff) = slots.select { |slot| slot.staff_id == staff.id && slot.rest? }.sum(&:duration_minutes)

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: ローテーションが無ければ、交代ありの配置(10:00〜17:00)を出勤した2人で交代し、16:30〜17:00 は1人が配置a・1人が配置b" do
      setup_site(shared:)
      a = place("配置a", from: "10:00", to: "17:00")
      b = place("配置b", type: "fixed", from: "16:30", to: "17:00")
      attend(2)
      assert_not a.open_on?(@date), "休憩中の人を出せる配置場所が無いので、休憩中の人が入る配置場所にしない"
      result = plan!

      assert_nil result.shortage
      assert_covered(a, "10:00", "17:00")
      assert_covered(b, "16:30", "17:00")
      assert_no_double_booking
      assert_everyone_scheduled
      assert_empty OpenPostFiller.gaps(@date)
      at = slots.select { |slot| slot.duty? && slot.start_minute == ShiftClock.minutes("16:30") }
      assert_equal [ a.id, b.id ].sort, at.map(&:post_id).sort
      assert_equal 2, at.map(&:staff_id).uniq.size
      assert @staffs.all? { |staff| rest_minutes(staff).positive? }, "どちらにも休憩が回る"
    end
  end

  test "交代ありの配置1つだけ・必要な時間あり・2人なら、2人で交代し、必要な時間の外は休憩" do
    setup_site(from: "09:00", to: "17:00")
    a = place("配置a", from: "10:00", to: "15:00")
    attend(2)
    plan!

    assert_covered(a, "10:00", "15:00")
    assert_no_double_booking
    assert_everyone_scheduled
    outside = slots.select { |slot| slot.start_minute < ShiftClock.minutes("10:00") || slot.start_minute >= ShiftClock.minutes("15:00") }
    assert outside.any?, "必要な時間の外のコマもある"
    assert outside.all?(&:rest?), "必要な時間の外は休憩"
    assert @staffs.all? { |staff| slots.any? { |slot| slot.staff_id == staff.id && slot.duty? } }, "2人とも交代で入る"
  end

  test "ローテーションが無い日は、自動配置で名札を付け、見込みの班に数え、配置のカードで人数の不足として数える" do
    setup_site
    a = place("配置a", from: "10:00", to: "17:00")
    b = place("配置b", type: "fixed", from: "16:30", to: "17:00")
    attend(2)
    posts = [ a, b ]
    result = StaffAllocator.new(posts:, staffs: @staffs, date: @date).call
    # 配置b(30分。1コマ以内)には名札を付けず、配置aを交代している人の休憩から入る(作り手の決め 2026-12-11 の2回目)
    assert_equal [ 1, 0 ], posts.map { |post| result.assignments[post.id.to_s].size }

    forecast = RestForecast.new(posts, @staffs, result.assignments, date: @date)
    assert_not forecast.open_post?(a)
    unit = forecast.for_post(a)
    assert_equal 1, unit.seats
    assert_operator unit.people, :>=, 1
    assert_nil DailyPlanBuilder.staff_shortage(posts, 2)
    assert_equal({ required: 2, attending: 1, short: 1 }, DailyPlanBuilder.staff_shortage(posts, 1))
  end

  test "ローテーションがある日は今までどおり、専用の人を取らず、その時間に休憩中の人が入る" do
    setup_site(from: "08:30", to: "17:00")
    RotationGroup.create!(name: "R", rotation_type: "multi_post", start_time: Time.zone.parse("08:30"), end_time: Time.zone.parse("17:00"),
                          slot_duration_minutes: 30)
    r1 = place("入口", type: "multi_post", code: "R")
    r2 = place("出口", type: "multi_post", code: "R")
    window = place("昼窓口", from: "12:00", to: "13:00")
    attend(4)
    assert window.open_on?(@date)
    plan!

    assert_empty WorkDay.for(@date).assignments[window.id.to_s], "自動配置で専用の人を取らない"
    members = RotationGroup.find_by!(name: "R").staffs_on(@date).ids
    duties = slots.select { |slot| slot.duty? && slot.post_id == window.id }
    assert duties.any?
    assert duties.all? { |slot| members.include?(slot.staff_id) }, "昼窓口に入るのはローテーションの休憩中の人"
    assert_covered(r1, "08:30", "17:00")
    assert_covered(r2, "08:30", "17:00")
    assert_covered(window, "12:00", "13:00")
    assert_no_double_booking
    assert_everyone_scheduled
  end

  test "一日中の交代ありの配置がある日も今までどおり、必要な時間のある交代ありの配置には休憩中の人が入る" do
    setup_site
    place("駐車場")
    window = place("昼窓口", from: "12:00", to: "13:00")
    attend(3)
    assert window.open_on?(@date)
    plan!

    assert_empty WorkDay.for(@date).assignments[window.id.to_s]
    assert_covered(window, "12:00", "13:00")
    assert_no_double_booking
    assert_everyone_scheduled
  end
end
