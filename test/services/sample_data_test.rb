require "test_helper"

class SampleDataTest < ActiveSupport::TestCase
  setup do
    RotationGroup.destroy_all
    Post.destroy_all
    Staff.destroy_all
    Qualification.destroy_all
    DayTemplate.destroy_all
    @date = Date.current
  end

  test "空のときだけ入り、そのまま自動配置と時間割作成まで通る" do
    assert SampleData.loadable?
    assert SampleData.load!(@date)
    assert SampleData.loaded?
    assert_equal 4, Post.where(sample: true).count
    assert_equal 6, Staff.attending_on(@date).count
    assert_not SampleData.load!(@date), "2回目は入らない"

    result = StaffAllocator.new(posts: Post.for_rotation.active_on(@date).to_a,
      staffs: Staff.attending_on(@date).to_a, date: @date).call
    results = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    assert results.all? { |r| r[:success] }
    assert ScheduleSlot.where(work_date: @date).exists?
  end

  test "データが登録済みなら入らない" do
    Staff.create!(name: "本物のスタッフ", staff_type: "社員")
    assert_not SampleData.loadable?
    assert_not SampleData.load!(@date)
    assert_not Post.exists?
  end

  test "消すとサンプルだけが消え、自分で登録したデータと割り当ては残る" do
    SampleData.load!(@date)
    own_post = Post.create!(name: "自分の門", required_count: 1, rotation_type: "single_post")
    own_staff = Staff.create!(name: "自分のスタッフ", staff_type: "社員")
    sample_post = Post.find_by!(name: "搬入口")
    sample_staff = Staff.find_by!(employee_number: "D001")
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    WorkDay.for(@date).update!(
      assignments: { sample_post.id.to_s => [ sample_staff.id ], own_post.id.to_s => [ own_staff.id, sample_staff.id ] },
      unassigned_staff_ids: [ sample_staff.id ]
    )

    SampleData.clear!

    assert_not SampleData.loaded?
    assert_equal [ own_post ], Post.all.to_a
    assert_equal [ own_staff ], Staff.all.to_a
    assert_not Qualification.exists?
    assert_not DayTemplate.exists?
    assert_not RotationGroup.where(name: SampleData::GROUP_NAMES).exists?
    work_day = WorkDay.for(@date)
    assert_equal({ own_post.id.to_s => [ own_staff.id ] }, work_day.assignments)
    assert_empty work_day.unassigned_staff_ids
  end

  test "サンプルを消しても、サンプルに無かった名前の空の班は残る(旧サンプルの名前でも)" do
    SampleData.load!(@date)
    mine = RotationGroup.create!(name: "駐車場")

    SampleData.clear!

    assert RotationGroup.exists?(mine.id), "旧サンプルの名前と同じでも、今回のサンプルに無ければ消さない"
  end

  test "サンプルを消すと、チェックリストは時間割の項目から未完了に戻る" do
    SampleData.load!(@date)
    RotationScheduleGenerator.call_grouped_by_code(date: @date)
    WorkDay.for(@date).issue_share_token!

    SampleData.clear!
    checklist = OnboardingChecklist.new(date: @date, work_day: WorkDay.for(@date))
    assert_equal 0, checklist.done_count
  end
end
