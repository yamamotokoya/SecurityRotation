require "test_helper"

# 人が足りない日に、どの配置場所を先に埋め、どれから空けるか(作り手の決め 2026-12-11 の3回目。
# SharedReliefScheduler の先頭の「人が足りないコマ」)。
# 重要な配置場所 → 一日中の配置場所 → 必要な時間のある短い配置場所 の順に埋め、足りない分は短い配置場所から空ける。
# 開発の現場で: 2人で入口・出口(一日中)・休憩所前(12:00〜13:00)を持つローテーションの日に、
# 入口 12:30〜13:00 と休憩所前 12:00〜12:30 が空いた(どれを空けるかの基準が無く、ローテーション順で回していた)。
class ShortStaffedPriorityTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: "09:00", end_time: "17:00", shared_relief: false)
    Current.site = sites(:one).reload
  end

  def rotation(name)
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
  end

  def place(name, code:, from: nil, to: nil, important: false)
    Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s, important:)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count)
    @staffs = (1..count).map { |i| Staff.create!(name: "出勤#{i}").tap { |s| s.work_histories.create!(work_date: @date) } }
  end

  def slots = ScheduleSlot.where(work_date: @date).includes(:post, :staff).to_a

  def half_hours(from = 9 * 60, to = 17 * 60) = (from...to).step(30).to_a

  def filled?(post, minute, all = slots)
    all.any? { |slot| slot.duty? && slot.post_id == post.id && slot.start_minute <= minute && minute < slot.end_minute }
  end

  def assert_no_double_booking(all = slots)
    all.group_by(&:staff_id).each_value do |list|
      list.sort_by(&:start_minute).each_cons(2) do |a, b|
        assert_operator a.end_minute, :<=, b.start_minute, "#{a.staff.name} が #{ShiftClock.label(b.start_minute)} に二重"
      end
    end
  end

  # 入口・出口(一日中)・休憩所前(12:00〜13:00)のローテーション。sequence は配置場所の名前の並び(ローテーション順)
  def build_gate(members:, sequence: %w[入口 出口 休憩所前], important: [], assign: true)
    @group = rotation("入口・出口")
    @posts = {
      "入口" => place("入口", code: @group.name, important: important.include?("入口")),
      "出口" => place("出口", code: @group.name, important: important.include?("出口")),
      "休憩所前" => place("休憩所前", code: @group.name, from: "12:00", to: "13:00", important: important.include?("休憩所前"))
    }
    @group.posts = @posts.values
    @group.update!(sequence_items: sequence.map { |name| { "type" => "post", "post_id" => @posts[name].id } })
    attend(members)
    @group.set_staffs_on!(@date, @staffs.map(&:id))
    if assign
      assignments = { @posts["入口"].id.to_s => [ @staffs[0].id ], @posts["出口"].id.to_s => [ @staffs[1].id ], @posts["休憩所前"].id.to_s => [] }
      WorkDay.for(@date).update!(assignments:)
    end
    @group
  end

  test "2人で入口・出口・休憩所前のときは、一日中の入口・出口を埋め、短い休憩所前から空ける" do
    build_gate(members: 2)
    assert RotationScheduleGenerator.new(@group, date: @date).call
    all = slots
    half_hours.each do |m|
      assert filled?(@posts["入口"], m, all), "入口 の #{ShiftClock.label(m)} が空いている"
      assert filled?(@posts["出口"], m, all), "出口 の #{ShiftClock.label(m)} が空いている"
    end
    assert_not filled?(@posts["休憩所前"], 12 * 60, all), "人が足りないので休憩所前を空ける"
    assert_no_double_booking(all)
  end

  test "ローテーション順で休憩所前が入口より前でも、2人なら一日中の入口・出口を埋める" do
    build_gate(members: 2, sequence: %w[休憩所前 入口 出口])
    assert RotationScheduleGenerator.new(@group, date: @date).call
    all = slots
    half_hours.each do |m|
      assert filled?(@posts["入口"], m, all), "入口 の #{ShiftClock.label(m)} が空いている"
      assert filled?(@posts["出口"], m, all), "出口 の #{ShiftClock.label(m)} が空いている"
    end
    assert_no_double_booking(all)
  end

  test "重要な配置場所は、一日中の配置場所より先に埋める(1人の日は重要な休憩所前に入る)" do
    build_gate(members: 2, important: %w[休憩所前])
    @group.set_staffs_on!(@date, [ @staffs[0].id ])
    WorkDay.for(@date).update!(assignments: { @posts["入口"].id.to_s => [ @staffs[0].id ] })
    assert RotationScheduleGenerator.new(@group, date: @date).call
    all = slots
    [ 12 * 60, 12 * 60 + 30 ].each { |m| assert filled?(@posts["休憩所前"], m, all), "重要な休憩所前 の #{ShiftClock.label(m)} を埋める" }
    (half_hours - [ 12 * 60, 12 * 60 + 30 ]).each do |m|
      assert filled?(@posts["入口"], m, all) || filled?(@posts["出口"], m, all), "#{ShiftClock.label(m)} は入口か出口に入る"
    end
    assert_no_double_booking(all)
  end

  test "重要な配置場所は、同じ一日中の配置場所より先に埋める(1人の日は重要な出口に入る)" do
    build_gate(members: 2, important: %w[出口])
    @group.set_staffs_on!(@date, [ @staffs[0].id ])
    WorkDay.for(@date).update!(assignments: { @posts["入口"].id.to_s => [ @staffs[0].id ] })
    assert RotationScheduleGenerator.new(@group, date: @date).call
    all = slots
    half_hours.each { |m| assert filled?(@posts["出口"], m, all), "重要な出口 の #{ShiftClock.label(m)} を埋める" }
  end

  test "人が足りている日(3人)は、休憩所前も埋まり、時間割は今までどおりローテーション順で回る" do
    build_gate(members: 3)
    assert RotationScheduleGenerator.new(@group, date: @date).call
    all = slots
    half_hours.each do |m|
      assert filled?(@posts["入口"], m, all), "入口 の #{ShiftClock.label(m)}"
      assert filled?(@posts["出口"], m, all), "出口 の #{ShiftClock.label(m)}"
    end
    [ 12 * 60, 12 * 60 + 30 ].each { |m| assert filled?(@posts["休憩所前"], m, all), "休憩所前 の #{ShiftClock.label(m)}" }
    assert_no_double_booking(all)
  end

  # 開発の現場の形: 休憩回しを現場全体で回す日に、入口・出口のローテーションが閉場の見回り(16:30〜17:00)の班と
  # 休憩回しを共有している(1つの班のまとまりと同じく、持ち場の人が席を順に回る)
  test "休憩回しを共有している日も、2人なら一日中の入口・出口を埋め、短い休憩所前から空ける" do
    sites(:one).update!(shared_relief: true)
    build_gate(members: 2)
    patrol = Post.create!(name: "閉場の見回り", rotation_type: "single_post", required_count: 1, need_start: "16:30", need_end: "17:00")
    patrol.post_activations.create!(active_date: @date)
    patrol_group = RotationGroup.for_post!(patrol)
    patrol_group.update!(start_time: Time.zone.parse("09:00"), end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    assert SharedReliefScheduler.new([ @group, patrol_group ], regulars: { @group.id => @staffs, patrol_group.id => [] }, relievers: [], date: @date).call
    all = slots
    half_hours.each do |m|
      assert filled?(@posts["入口"], m, all), "入口 の #{ShiftClock.label(m)} が空いている"
      assert filled?(@posts["出口"], m, all), "出口 の #{ShiftClock.label(m)} が空いている"
    end
    assert_no_double_booking(all)
  end

  test "一日中の配置場所だけのローテーションでも、人が足りなければ重要な配置場所を空けない" do
    group = rotation("三門")
    posts = [ place("東門", code: group.name), place("西門", code: group.name), place("正門", code: group.name, important: true) ]
    group.posts = posts
    attend(2)
    group.set_staffs_on!(@date, @staffs.map(&:id))
    assert RotationScheduleGenerator.new(group, date: @date).call
    all = slots
    half_hours.each { |m| assert filled?(posts.last, m, all), "重要な正門 の #{ShiftClock.label(m)} が空いている" }
    half_hours.each { |m| assert_equal 2, all.count { |slot| slot.duty? && slot.start_minute == m }, "#{ShiftClock.label(m)} は2人とも配置" }
    assert_no_double_booking(all)
  end
end
