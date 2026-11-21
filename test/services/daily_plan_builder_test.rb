require "test_helper"

# 「配置から時間割まで」を1回で作る(DailyPlanBuilder。ROADMAP 2-14)
class DailyPlanBuilderTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    Current.work_date = @day
    RotationGroup.create!(name: "正門・東口", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 60)
    @gate = Post.create!(name: "正門", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
    @east = Post.create!(name: "東口", rotation_type: "multi_post", rotation_group_code: "正門・東口", base_post: true)
    @dock = Post.create!(name: "搬入口", rotation_type: "single_post", base_post: true)
    @staffs = %w[佐藤 鈴木 高橋 田中 伊藤].map { |name| attend(name) }
  end

  def attend(name, day = @day)
    Staff.create!(name:, staff_type: "アルバイト").tap { |staff| staff.work_histories.create!(work_date: day) }
  end

  def slots_on(day)
    ScheduleSlot.where(work_date: day).order(:staff_id, :start_time).pluck(:staff_id, :post_id, :slot_type, :start_time)
  end

  test "出勤を付けただけの日でも、基本の配置場所へ配置して、班ごとの時間割まで作る" do
    result = DailyPlanBuilder.new(date: @day).call

    assert_equal :created, result.status
    assert result.success?
    assert_equal 2, result.groups.size, "班「正門・東口」と搬入口"
    assert_empty result.failed_groups
    assert_equal [ @gate, @east, @dock ].map(&:id).sort, WorkDay.for(@day).assignments.keys.map(&:to_i).sort
    staffed = ScheduleSlot.where(work_date: @day).distinct.pluck(:staff_id)
    assert_equal @staffs.map(&:id).sort, staffed.sort, "出勤の5人とも時間割に入る"
  end

  test "自動配置の画面で［自動配置］→［時間割を作る］と押したときと同じ時間割になる" do
    DailyPlanBuilder.new(date: @day, policy: "standard").allocate
    work_day = WorkDay.for(@day)
    RotationScheduleGenerator.call_grouped_by_code(date: @day, assignments: work_day.assignments, standby: work_day.standby_groups)
    two_steps = [ work_day.reload.assignments, slots_on(@day) ]

    DailyPlanBuilder.new(date: @day, policy: "standard").call
    assert_equal two_steps, [ WorkDay.for(@day).assignments, slots_on(@day) ]
  end

  test "方針を渡さなければ、その日に最後に選んだ方針(画面の既定)で配置する" do
    WorkDay.for(@day).update!(policy: "balanced_pair")
    assert_equal "balanced_pair", DailyPlanBuilder.new(date: @day).call.policy
    assert_equal "standard", DailyPlanBuilder.new(date: @day + 1).allocate.policy
  end

  test "前の日に、翌日の分を作れる(ほかの日の時間割には触れない)" do
    DailyPlanBuilder.new(date: @day).call
    today = slots_on(@day)
    tomorrow_staff = attend("翌日の人", @day + 1)
    @staffs.first(2).each { |staff| staff.work_histories.create!(work_date: @day + 1) }

    result = DailyPlanBuilder.new(date: @day + 1).call
    assert_equal :created, result.status
    assert_equal today, slots_on(@day)
    assert_includes ScheduleSlot.where(work_date: @day + 1).pluck(:staff_id), tomorrow_staff.id
  end

  test "出勤が上限を超えた日は、配置も時間割も作らない(自動配置・時間割の作成と同じ止め方)" do
    Current.organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    (Organization::FREE_ATTENDANCE_LIMIT + 1 - @staffs.size).times { |n| attend("応援#{n}") }

    result = DailyPlanBuilder.new(date: @day).call
    assert_equal :limit_exceeded, result.status
    assert result.stopped?
    assert_equal AttendanceLimit.new(@day).exceeded_message("作成"), result.message
    assert_empty WorkDay.for(@day).assignments
    assert_not ScheduleSlot.where(work_date: @day).exists?
  end

  test "出勤者がいない日は、配置せずに何が足りないかを返す" do
    result = DailyPlanBuilder.new(date: @day + 3).call
    assert_equal :missing, result.status
    assert_equal [ :staffs ], result.missing
    assert result.staffs_registered
  end

  test "全部外した日は、基本の配置場所があっても配置場所が足りないと返す" do
    PostActivation.replace_on!(@day, {})
    result = DailyPlanBuilder.new(date: @day).call
    assert_equal :missing, result.status
    assert_equal [ :posts ], result.missing
  end

  test "作り直すと、その日の例外配置は持ち越さない(［時間割を作る］と同じ)" do
    DailyPlanBuilder.new(date: @day).call
    group = RotationGroup.find_by!(name: "正門・東口")
    staff = group.staffs_on(@day).first
    ScheduleOverride.create!(rotation_group: group, staff:, work_date: @day, start_time: Time.zone.parse("09:00"), slot_type: "rest")

    DailyPlanBuilder.new(date: @day).call
    assert_not group.overrides_on(@day).exists?
  end

  test "必要人数に出勤者が足りないときは、配置して時間割も作り、足りない人数を返す" do
    @dock.update!(required_count: 5)
    result = DailyPlanBuilder.new(date: @day).call
    assert_equal :created, result.status
    assert_equal({ required: 7, attending: 5, short: 2 }, result.shortage)
  end

  test "時間割の作成の途中で止まったら、配置も押す前に戻る(1つのトランザクション)" do
    RotationScheduleGenerator.stub(:call_grouped_by_code, ->(**) { raise "途中で止まった" }) do
      assert_raises(RuntimeError) { DailyPlanBuilder.new(date: @day).call }
    end
    assert_empty WorkDay.for(@day).assignments
    assert_not ScheduleSlot.where(work_date: @day).exists?
  end
end
