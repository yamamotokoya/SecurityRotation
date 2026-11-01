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

  test "例外配置は、その席に付いたものとして一緒に入れ替える" do
    @circle.schedule_overrides.create!(staff: @yamamoto, work_date: @date, start_time: Time.zone.parse("08:30"), slot_type: :rest)
    @circle.schedule_overrides.create!(staff: @sato, work_date: @date, start_time: Time.zone.parse("08:30"), slot_type: :rest)

    swap!(@yamamoto, @circle, @sato, @circle)

    assert_equal [ @sato.id, @yamamoto.id ].sort, @circle.overrides_on(@date).map(&:staff_id).sort
  end

  test "ほかのグループのコマと時間が重なる入れ替えはしない" do
    other = RotationGroup.create!(name: "応援", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"), slot_duration_minutes: 60)
    other.schedule_slots.create!(staff: @suzuki, post: @parking, start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("09:00"),
      slot_type: :duty, work_date: @date)

    # 鈴木は「応援」でも 8 時台に入っているので、山本の 8 時台のコマは受け持てない
    error = assert_raises(StaffDaySwap::Error) { swap!(@yamamoto, @circle, @suzuki, @single) }
    assert_match "重なる", error.message
  end
end
