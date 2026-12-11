require "test_helper"

# 必要な時間が1コマ以内の配置場所(作り手の決め 2026-12-11。Post の先頭の「必要な時間」の (D))。
# 本番で: 始業〜終業 10:00〜17:00、配置A(交代あり 10:00〜16:30)・配置B(交代なし 16:00〜16:30)・配置C(交代なし 16:30〜17:00)
# に2人で、配置Cにだれも入らなかった(配置Aと配置Bに1人ずつ名札が付き、配置Cに回る人がいなかった)。
# 1コマ以内の配置場所は、交代あり・交代なしに関係なく、その時間に休憩中の人が入る(専用の人を取らない)。
class ShortPostTest < ActiveSupport::TestCase
  def setup_site(shared: false, from: "10:00", to: "17:00")
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: from, end_time: to, shared_relief: shared)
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

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :rotation_group, :staff).to_a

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

  # 出勤した人はみな、始業から終業まで時間割にいる
  def assert_everyone_whole_day(from = "10:00", to = "17:00")
    @staffs.each do |staff|
      mine = slots.select { |slot| slot.staff_id == staff.id }
      half_hours(from, to).each do |m|
        assert mine.any? { |slot| slot.start_minute <= m && m < slot.end_minute }, "#{staff.name} の #{ShiftClock.label(m)} が無い"
      end
    end
  end

  def build_example
    @a = place("配置A", from: "10:00", to: "16:30")
    @b = place("配置B", type: "fixed", from: "16:00", to: "16:30")
    @c = place("配置C", type: "fixed", from: "16:30", to: "17:00")
    attend(2)
  end

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: 1コマ以内の交代なしの配置B・Cには、配置Aを交代している2人のうち休憩の人が入り、終業まで全部埋まる" do
      setup_site(shared:)
      build_example
      result = plan!

      assert_nil result.shortage
      assert_covered(@a, "10:00", "16:30")
      assert_covered(@b, "16:00", "16:30")
      assert_covered(@c, "16:30", "17:00")
      assert_no_double_booking
      assert_everyone_whole_day
      assert_empty OpenPostFiller.gaps(@date)
      late = slots.select { |slot| slot.start_minute == ShiftClock.minutes("16:30") }
      assert_equal 1, late.count(&:rest?), "16:30〜17:00 は、配置Cに1人・もう1人は休憩"
      assert @staffs.all? { |staff| slots.any? { |slot| slot.staff_id == staff.id && slot.rest? } }, "どちらにも休憩が回る"
    end
  end

  test "自動配置・休憩の見込み・人数の不足も、1コマ以内の配置場所に専用の人を取らない答えになる" do
    setup_site
    build_example
    posts = [ @a, @b, @c ]
    assert @b.open_on?(@date)
    assert @c.open_on?(@date)
    assert_not @a.open_on?(@date), "配置Aは今までどおり、その配置場所の人で交代する(1コマより長い)"
    result = StaffAllocator.new(posts:, staffs: @staffs, date: @date).call
    assert_equal 1, result.assignments[@a.id.to_s].size
    assert_empty result.assignments[@b.id.to_s]
    assert_empty result.assignments[@c.id.to_s]

    assert_nil DailyPlanBuilder.staff_shortage(posts, 2)
    assert_equal({ required: 2, attending: 1, short: 1 }, DailyPlanBuilder.staff_shortage(posts, 1))

    forecast = RestForecast.new(posts, @staffs, result.assignments, date: @date)
    assert forecast.open_post?(@b)
    assert forecast.open_post?(@c)
    assert_equal 2, forecast.for_post(@a).people, "2人とも配置Aの交代に入る"
  end

  test "1コマより長い交代なしの配置は、今までどおり専用の人が入る" do
    setup_site
    a = place("配置A", from: "10:00", to: "16:30")
    c = place("配置C", type: "fixed", from: "16:00", to: "17:00")
    attend(2)
    assert_not c.open_on?(@date)
    result = StaffAllocator.new(posts: [ a, c ], staffs: @staffs, date: @date).call
    assert_equal 1, result.assignments[c.id.to_s].size
    plan!
    assert_covered(c, "16:00", "17:00")
    assert_no_double_booking
  end

  test "1コマの長さは、その配置場所の交代の間隔で数える(60分の交代なら60分の配置も1コマ以内)" do
    setup_site
    place("駐車場")
    c = place("閉館の見回り", type: "fixed", from: "16:00", to: "17:00")
    assert_not c.open_on?(@date), "30分の交代なら、60分は1コマより長い"
    RotationGroup.for_post!(c).update!(slot_duration_minutes: 60)
    assert Post.find(c.id).open_on?(@date)
  end

  test "1コマ以内の交代ありの配置も、ローテーションの無い日に、ほかの配置場所の休憩の人が入る" do
    setup_site
    a = place("配置A", from: "10:00", to: "16:30")
    d = place("配置D", from: "12:00", to: "12:30")
    attend(2)
    assert d.open_on?(@date)
    plan!
    assert_empty WorkDay.for(@date).assignments[d.id.to_s]
    assert_covered(a, "10:00", "16:30")
    assert_covered(d, "12:00", "12:30")
    assert_no_double_booking
    assert_everyone_whole_day
  end

  test "休憩の人を出す配置場所が無い日(1コマ以内の配置場所だけ)は、今までどおり専用の人が入る" do
    setup_site
    b = place("配置B", type: "fixed", from: "16:00", to: "16:30")
    c = place("配置C", type: "fixed", from: "16:30", to: "17:00")
    attend(2)
    assert_not b.open_on?(@date)
    plan!
    assert_covered(b, "16:00", "16:30")
    assert_covered(c, "16:30", "17:00")
    assert_no_double_booking
  end

  test "休憩の時間を決めた交代なしの配置は、1コマ以内でも今までどおり専用の人が入る" do
    setup_site
    place("駐車場")
    b = place("配置B", type: "fixed", from: "12:00", to: "12:30")
    b.update!(break_start: "12:00", break_end: "12:10")
    assert_not b.open_on?(@date)
  end
end
