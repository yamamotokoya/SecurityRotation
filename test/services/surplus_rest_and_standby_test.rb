require "test_helper"

# 余った人は1人でも「休憩」になり、責任者が ✎ の「待機にする」で、その人のそのコマだけ待機に変えられる
class SurplusRestAndStandbyTest < ActiveSupport::TestCase
  setup do
    @date = Date.current + 200
  end

  def active_post(name, type, code: nil, required: 1)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name) = Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) }

  def run_day!(posts)
    result = StaffAllocator.new(posts:, staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
  end

  def off_duty_types = ScheduleSlot.where(work_date: @date).where.not(slot_type: :duty).group(:slot_type).count

  test "3人で2か所を回す班は、余った1人のコマが待機ではなく休憩になる" do
    %w[一 二 三].each { |name| staff(name) }
    run_day!([ active_post("入口", "multi_post", code: "検証班"), active_post("受付", "multi_post", code: "検証班") ])

    assert_equal({ "rest" => 18 }, off_duty_types, "08:00〜17:00 の30分交代で、空いたコマは全部休憩")
  end

  test "交代ありの配置場所を2人で回すと、交代で外れたコマは休憩になる" do
    %w[一 二].each { |name| staff(name) }
    run_day!([ active_post("通用口", "single_post") ])

    assert_equal({ "rest" => 18 }, off_duty_types)
  end

  test "余りが2人以上でも、待機は自動では入らない" do
    %w[一 二 三 四].each { |name| staff(name) }
    run_day!([ active_post("入口", "multi_post", code: "検証班"), active_post("受付", "multi_post", code: "検証班") ])

    assert_equal [ "rest" ], off_duty_types.keys
  end

  test "休憩のコマを例外で待機にすると、その班を作り直しても待機のまま残り、休憩の合計にも数える" do
    a = active_post("入口", "multi_post", code: "検証班")
    b = active_post("受付", "multi_post", code: "検証班")
    staffs = [ staff("一"), staff("二"), staff("三") ]
    run_day!([ a, b ])
    group = RotationGroup.find_by!(name: "検証班")
    resting = group.slots_on(@date).rest.order(:start_time).first
    minutes_before = RestSummary.new(@date).minutes_for(resting.staff)

    group.schedule_overrides.create!(staff: resting.staff, start_time: resting.start_time, work_date: @date, slot_type: :standby)
    RotationScheduleGenerator.new(group, date: @date).call

    slot = group.slots_on(@date).find_by!(staff: resting.staff, start_time: resting.start_time)
    assert slot.standby?, "そのコマは待機"
    assert_nil slot.post
    assert_equal minutes_before, RestSummary.new(@date).minutes_for(resting.staff), "待機も休憩として数える(合計は変わらない)"
    assert_equal 1, group.slots_on(@date).standby.count, "待機になるのは選んだコマだけ"
    assert_equal staffs.size * 18, group.slots_on(@date).count
  end

  test "班をまたいで休憩回しを共有する班でも、例外の待機は配置場所の無い待機のコマになる" do
    Site.update_all(shared_relief: true)
    posts = [ active_post("単独A", "single_post"), active_post("単独B", "single_post") ]
    3.times { |i| staff("共有#{i + 1}") }
    run_day!(posts)
    resting = ScheduleSlot.where(work_date: @date).rest.order(:start_time).first
    group = resting.rotation_group
    assert SharedReliefScheduler.shared_on?(group, @date), "前提: 共有している"

    group.schedule_overrides.create!(staff: resting.staff, start_time: resting.start_time, work_date: @date, slot_type: :standby)
    RotationScheduleGenerator.new(group, date: @date).call

    slots = ScheduleSlot.where(work_date: @date, staff: resting.staff, start_time: resting.start_time)
    assert_equal [ [ "standby", nil ] ], slots.pluck(:slot_type, :post_id), "持ち場の無い勤務にならず、待機になる"
    times = ScheduleSlot.where(work_date: @date).distinct.pluck(:start_time)
    times.each do |time|
      assert_equal posts.map(&:id).sort, ScheduleSlot.where(work_date: @date, start_time: time, slot_type: :duty).pluck(:post_id).sort,
                   "#{time.strftime('%H:%M')} の席は全部埋まる"
    end
  end
end
