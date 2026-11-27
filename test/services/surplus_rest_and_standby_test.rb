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
end
