require "test_helper"

class StaffDaySwapTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @gate = Post.create!(name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口")
    @east = Post.create!(name: "東口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口")
    @parking = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    @yamamoto = Staff.create!(name: "山本", employee_number: "S1")
    @sato = Staff.create!(name: "佐藤", employee_number: "S2")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "S3")
    @tanaka = Staff.create!(name: "田中", employee_number: "S4")

    @circle = group("正門・東口", [ @gate, @east ], [ @yamamoto, @sato ])
    @single = group("駐車場", [ @parking ], [ @suzuki ])
    WorkDay.for(@date).update!(
      assignments: { @gate.id.to_s => [ @yamamoto.id ], @east.id.to_s => [ @sato.id ], @parking.id.to_s => [ @suzuki.id ] },
      unassigned_staff_ids: [ @tanaka.id ],
      assignment_notes: { @parking.id.to_s => { "reasons" => { @suzuki.id.to_s => [ "スコアが近い" ] }, "warnings" => [] } }
    )
  end

  def group(name, posts, staffs)
    g = RotationGroup.create!(name:, start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    g.post_ids = posts.map(&:id)
    g.set_staffs_on!(@date, staffs.map(&:id))
    RotationScheduleGenerator.new(g, date: @date).call
    g
  end

  def swap!(a, ga, b, gb)
    StaffDaySwap.new(date: @date, staff_a_id: a.id, group_a: ga, staff_b_id: b.id, group_b: gb).call
  end

  test "別のグループの人と、その日のローテーションを丸ごと入れ替える" do
    yamamoto_posts = @circle.slots_on(@date).where(staff: @yamamoto).order(:start_time).map(&:post_id)

    swap!(@yamamoto, @circle, @suzuki, @single)

    assert_equal yamamoto_posts, @circle.slots_on(@date).where(staff: @suzuki).order(:start_time).map(&:post_id)
    assert @single.slots_on(@date).where(staff: @suzuki).none?
    assert @single.slots_on(@date).where(staff: @yamamoto).exists?
    assert_equal [ @sato.id, @suzuki.id ].sort, @circle.staffs_on(@date).map(&:id).sort
    assert_equal [ @yamamoto.id ], @single.staffs_on(@date).map(&:id)
  end

  test "別のグループと入れ替えると、自動配置の結果も入れ替わり、作り直しても戻らない" do
    swap!(@yamamoto, @circle, @suzuki, @single)

    work_day = WorkDay.for(@date)
    assert_equal [ @suzuki.id ], work_day.assignments[@gate.id.to_s]
    assert_equal [ @yamamoto.id ], work_day.assignments[@parking.id.to_s]
    assert_equal({ @yamamoto.id.to_s => [ "手動で変更" ] }, work_day.assignment_notes[@parking.id.to_s]["reasons"])

    RotationScheduleGenerator.new(@single, date: @date).call
    assert @single.slots_on(@date).where(staff: @yamamoto).exists?
  end

  test "待機の人と入れ替えると、自動配置画面でも待機と担当が入れ替わる" do
    @single.set_staffs_on!(@date, [ @suzuki.id, @tanaka.id ])
    RotationScheduleGenerator.new(@single, date: @date).call

    swap!(@yamamoto, @circle, @tanaka, @single)

    work_day = WorkDay.for(@date)
    assert_equal [ @tanaka.id ], work_day.assignments[@gate.id.to_s]
    assert_equal [ @yamamoto.id ], work_day.unassigned_staff_ids.map(&:to_i)
  end

  test "同じグループの中でも入れ替えられる(所属と自動配置の結果は変えない)" do
    yamamoto_posts = @circle.slots_on(@date).where(staff: @yamamoto).order(:start_time).map(&:post_id)

    swap!(@yamamoto, @circle, @sato, @circle)

    assert_equal yamamoto_posts, @circle.slots_on(@date).where(staff: @sato).order(:start_time).map(&:post_id)
    assert_equal [ @yamamoto.id ], WorkDay.for(@date).assignments[@gate.id.to_s]
  end

  test "時間割のマスの変更は、その1日と一緒に相手へ移る(2人とも同じ時刻に変えてあっても)" do
    @circle.schedule_overrides.create!(staff: @yamamoto, work_date: @date, start_time: Time.zone.parse("08:30"), slot_type: :rest)
    @circle.schedule_overrides.create!(staff: @sato, work_date: @date, start_time: Time.zone.parse("08:30"), slot_type: :rest)
    @circle.schedule_overrides.create!(staff: @yamamoto, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest)

    swap!(@yamamoto, @circle, @sato, @circle)

    moved = ScheduleOverride.where(work_date: @date).map { |change| [ change.staff_id, change.start_time.strftime("%H:%M") ] }.sort
    assert_equal [ [ @sato.id, "08:00" ], [ @sato.id, "08:30" ], [ @yamamoto.id, "08:30" ] ].sort, moved
  end

  test "ほかのグループに入れたマスの変更も、人について相手へ移る" do
    @single.schedule_overrides.create!(staff: @yamamoto, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest)
    swap!(@yamamoto, @circle, @suzuki, @single)
    assert_equal [ @suzuki.id ], ScheduleOverride.where(work_date: @date).pluck(:staff_id)
  end

  test "ほかのグループのコマと時間が重なる入れ替えはしない" do
    other = RotationGroup.create!(name: "応援", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 60)
    other.schedule_slots.create!(staff: @suzuki, post: @parking, start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"),
      slot_type: :duty, work_date: @date)

    # 鈴木は「応援」でも 8 時台に入っているので、山本の 8 時台のコマは受け持てない
    error = assert_raises(StaffDaySwap::Error) { swap!(@yamamoto, @circle, @suzuki, @single) }
    assert_match "重なる", error.message
  end

  # ---- 休憩回しの人と、ローテーションに入っていない配置の人(作り手の声 2026-11-27) ----
  test "休憩回しを共有する日に、休憩回しの人と交代なしの配置の人の1日を丸ごと入れ替えられ、作り直しても元に戻らない" do
    ScheduleSlot.delete_all
    RotationGroupStaff.delete_all
    Site.update_all(shared_relief: true)
    sites(:one).reload
    day = @date
    north = Post.create!(name: "北口", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: day) }
    monitor = Post.create!(name: "モニター室", required_count: 1, rotation_type: "fixed").tap { |p| p.post_activations.create!(active_date: day) }
    [ @gate, @east, @parking ].each { |p| p.post_activations.create!(active_date: day) }
    people = 6.times.map { |i| Staff.create!(name: "回し#{i + 1}").tap { |s| s.work_histories.create!(work_date: day) } }
    RotationScheduleGenerator.call_grouped_by_code(date: day)
    relievers = SharedReliefScheduler.shared_reliever_ids(sites(:one).id, day)
    reliever = people.find { |p| relievers.include?(p.id) }
    assert reliever, "前提: 休憩回しの人がいる"
    monitor_group = RotationGroup.find_by!(name: "モニター室")
    keeper = monitor_group.slots_on(day).first.staff
    reliever_slots = ScheduleSlot.where(work_date: day, staff: reliever).map { |slot| [ slot.rotation_group_id, slot.start_minute, slot.slot_type, slot.post_id ] }.sort
    home = ScheduleSlot.where(work_date: day, staff: reliever).first.rotation_group

    StaffDaySwap.new(date: day, staff_a_id: reliever.id, group_a: home, staff_b_id: keeper.id, group_b: monitor_group).call

    assert_equal reliever_slots, ScheduleSlot.where(work_date: day, staff: keeper).map { |slot| [ slot.rotation_group_id, slot.start_minute, slot.slot_type, slot.post_id ] }.sort,
                 "休憩回しの1日(いくつものローテーションのコマ)を、そのまま受け取る"
    assert_equal [ monitor.id ], ScheduleSlot.where(work_date: day, staff: reliever, slot_type: :duty).distinct.pluck(:post_id)
    assert_includes SharedReliefScheduler.shared_reliever_ids(sites(:one).id, day), keeper.id, "共有の記録も入れ替わる"

    assert RotationScheduleGenerator.new(home, date: day).call
    assert RotationScheduleGenerator.new(monitor_group, date: day).call
    assert_equal [ monitor.id ], ScheduleSlot.where(work_date: day, staff: reliever, slot_type: :duty).distinct.pluck(:post_id), "作り直しても元に戻らない"
    double = ScheduleSlot.where(work_date: day).group_by { |slot| [ slot.staff_id, slot.start_minute ] }.select { |_, list| list.size > 1 }
    assert_empty double
  end

  test "入れ替えると、だれかが自分の来る時刻より前のコマを受け持つことになるなら、入れ替えない" do
    @single.rotation_group_staffs.where(staff: @suzuki, work_date: @date).update_all(arrival_minute: 9 * 60)
    error = assert_raises(StaffDaySwap::Error) { swap!(@yamamoto, @circle, @suzuki, @single) }
    assert_match "09:00から来るため、入れ替えられません", error.message
  end
end
