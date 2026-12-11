require "test_helper"

# 交代なしの配置の、必要な時間の外(作り手の決め 2026-12-10。Post の先頭の「必要な時間」・RotationScheduleGenerator の先頭)。
# 本番で: 配置a(交代あり 10:00〜17:00)・配置b(交代なし 16:30〜17:00)に2人で、配置bの人が 16:30 まで待機、
# 配置aの人は休憩なしになっていた。配置bの人は、必要な時間の外は配置aの交代・休憩回しに入る。
# 1コマ以内(30分)の交代なしの配置には休憩中の人が入るようになった(作り手の決め 2026-12-11。short_post_test)ので、
# ここでは1コマより長い 16:00〜17:00 の交代なしの配置で確かめる。
class FixedPostOutsideNeedTest < ActiveSupport::TestCase
  def setup_site(shared:)
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: shared)
    Current.site = sites(:one).reload
  end

  def place(name, type: "single_post", code: nil, from: nil, to: nil, break_from: nil, break_to: nil)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s,
                 break_start: break_from.to_s, break_end: break_to.to_s)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count)
    @staffs = (1..count).map { |i| Staff.create!(name: "出勤#{i}").tap { |s| s.work_histories.create!(work_date: @date) } }
  end

  def plan! = assert_equal(:created, DailyPlanBuilder.new(date: @date).call.status)

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :rotation_group).to_a

  def half_hours(from = "10:00", to = "17:00") = (ShiftClock.minutes(from)...ShiftClock.minutes(to)).step(30).to_a

  # その配置場所に、from〜to のどの30分も1人ずつ入っている
  def assert_covered(post, from = "10:00", to = "17:00")
    half_hours(from, to).each do |m|
      count = slots.count { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= m && m < slot.end_minute }
      assert_equal 1, count, "#{post.name} の #{ShiftClock.label(m)} に #{count}人"
    end
  end

  # 同じ人を同じ時間に二重に入れない
  def assert_no_double_booking
    slots.group_by(&:staff_id).each do |_, list|
      list.sort_by(&:start_minute).each_cons(2) do |a, b|
        assert_operator a.end_minute, :<=, b.start_minute, "#{a.staff.name} が #{ShiftClock.label(b.start_minute)} に二重"
      end
    end
  end

  def rest_minutes(staff) = slots.select { |slot| slot.staff_id == staff.id && slot.rest? }.sum(&:duration_minutes)

  def fixed_person(post) = slots.find { |slot| slot.duty? && slot.post_id == post.id }.staff

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: 交代なしの配置(16:00〜17:00)の人は、必要な時間の外は交代ありの配置の交代・休憩回しに入り、待機にならない" do
      setup_site(shared:)
      a = place("配置a")
      b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
      attend(2)
      plan!

      assert_covered(a)
      assert_covered(b, "16:30", "17:00")
      assert_no_double_booking
      assert_empty slots.select(&:standby?), "待機のコマが残っている"
      rests = @staffs.map { |staff| rest_minutes(staff) }
      assert rests.all?(&:positive?), "休憩が0分の人がいる: #{rests}"
      assert_operator rests.max - rests.min, :<=, 30, "休憩の差が30分より大きい: #{rests}"
      # 16:30〜17:00 は、1人が配置a、1人が配置b
      person = fixed_person(b)
      assert slots.any? { |slot| slot.duty? && slot.post_id == a.id && slot.start_minute == ShiftClock.minutes("16:30") && slot.staff_id != person.id }
    end
  end

  test "必要な時間が昼(12:00〜13:00)でも、その時間だけ交代なしの配置に入り、ほかの時間は交代・休憩回しに入る" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "12:00", to: "13:00")
    attend(2)
    plan!

    assert_covered(a)
    assert_covered(b, "12:00", "13:00")
    assert_no_double_booking
    assert_empty slots.select(&:standby?)
    person = fixed_person(b)
    assert slots.any? { |slot| slot.staff_id == person.id && slot.post_id == a.id && slot.start_minute >= ShiftClock.minutes("13:00") },
           "13:00 から後も配置aの交代に戻る"
    assert @staffs.all? { |staff| rest_minutes(staff).positive? }
  end

  test "休憩の時間を決めた交代なしの配置は今までどおり、必要な時間の外は待機で、ほかの班に入らない" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "13:00", to: "17:00", break_from: "15:00", break_to: "15:30")
    attend(2)
    plan!

    person = fixed_person(b)
    mine = slots.select { |slot| slot.staff_id == person.id }
    assert mine.all? { |slot| slot.rotation_group.fixed? }, "交代なしの配置の班の外に入っている"
    assert_equal half_hours("10:00", "13:00").size, mine.count(&:standby?)
    assert mine.any? { |slot| slot.rest? && slot.start_minute == ShiftClock.minutes("15:00") }, "休憩の時間は休憩"
    assert_covered(a)
    assert_no_double_booking
  end

  test "一日中の交代なしの配置は今までどおり(ほかの班に入らない)" do
    setup_site(shared: false)
    place("配置a")
    b = place("配置b", type: "fixed")
    attend(2)
    plan!

    person = fixed_person(b)
    assert slots.select { |slot| slot.staff_id == person.id }.all? { |slot| slot.duty? && slot.post_id == b.id }
    assert_covered(b)
  end

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: ローテーション(2か所)と一緒でも、交代なしの配置の人は必要な時間の外にローテーションの交代・休憩回しに入る" do
      setup_site(shared:)
      RotationGroup.create!(name: "R", rotation_type: "multi_post", start_time: Time.zone.parse("10:00"), end_time: Time.zone.parse("17:00"),
                            slot_duration_minutes: 30)
      r1 = place("入口", type: "multi_post", code: "R")
      r2 = place("出口", type: "multi_post", code: "R")
      b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
      attend(3)
      plan!

      assert_covered(r1)
      assert_covered(r2)
      assert_covered(b, "16:30", "17:00")
      assert_no_double_booking
      assert_empty slots.select(&:standby?)
      assert @staffs.all? { |staff| rest_minutes(staff).positive? }
    end
  end

  test "休憩回しを共有する2つの交代ありの配置と一緒でも、交代なしの配置の人は必要な時間の外に休憩回しに入る" do
    setup_site(shared: true)
    a1 = place("配置a1")
    a2 = place("配置a2")
    b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
    attend(3)
    plan!

    assert_covered(a1)
    assert_covered(a2)
    assert_covered(b, "16:30", "17:00")
    assert_no_double_booking
    assert_empty slots.select(&:standby?)
    assert @staffs.all? { |staff| rest_minutes(staff).positive? }
  end

  test "どちらかの班だけ作り直しても二重にならず、交代なしの配置の必要な時間を変えて作り直すと、もう一方の班も合わせて作り直す" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
    attend(2)
    plan!
    group_a = RotationGroup.find_by!(name: "配置a")
    group_b = RotationGroup.find_by!(name: "配置b")

    assert RotationScheduleGenerator.new(group_a, date: @date).call
    assert_covered(a)
    assert_covered(b, "16:30", "17:00")
    assert_no_double_booking

    b.update!(need_start: "15:00", need_end: "17:00")
    assert RotationScheduleGenerator.new(group_b, date: @date).call
    assert_covered(a)
    assert_covered(b, "15:00", "17:00")
    assert_no_double_booking
    assert_empty slots.select(&:standby?)
  end

  test "交代なしの配置が2つあっても、どちらの人も必要な時間の外は交代ありの配置の交代・休憩回しに入る" do
    setup_site(shared: false)
    a = place("配置a")
    b1 = place("配置b1", type: "fixed", from: "16:00", to: "17:00")
    b2 = place("配置b2", type: "fixed", from: "10:00", to: "11:00")
    attend(3)
    plan!

    assert_covered(a)
    assert_covered(b1, "16:30", "17:00")
    assert_covered(b2, "10:00", "11:00")
    assert_no_double_booking
    assert_empty slots.select(&:standby?)
    [ fixed_person(b1), fixed_person(b2) ].each do |person|
      assert slots.any? { |slot| slot.staff_id == person.id && slot.post_id == a.id }, "#{person.name} が配置aの交代に入っていない"
    end
    assert @staffs.all? { |staff| rest_minutes(staff).positive? }
  end

  test "入れる先の交代ありの配置が動いていない時間(交代なしの配置の班だけが早く始まる)は、今までどおり待機" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
    RotationGroup.for_post!(b).update!(start_time: Time.zone.parse("09:00"))
    attend(2)
    plan!

    person = fixed_person(b)
    early = slots.select { |slot| slot.staff_id == person.id && slot.start_minute < ShiftClock.minutes("10:00") }
    assert_equal 2, early.size
    assert early.all?(&:standby?)
    assert_empty slots.select { |slot| slot.standby? && slot.start_minute >= ShiftClock.minutes("10:00") }
    assert_covered(a)
    assert_no_double_booking
  end
end
