require "test_helper"

class RotationScheduleGeneratorTest < ActiveSupport::TestCase
  test "call_grouped_by_code only assigns staffs attending today" do
    # フィクスチャの配置場所が同じ出勤者プールを取り合ってしまい検証しづらいため、
    # このテストでは配置場所を1つだけの状態にして検証する
    # (RotationGroupを先に消すとdependent: :destroyでjoinテーブルも片付く)
    RotationGroup.destroy_all
    Post.destroy_all
    my_post = Post.create!(name: "テスト配置場所", required_count: 1, rotation_type: "single_post")

    attending = staffs(:one)
    attending.work_histories.find_or_create_by!(work_date: Date.today)

    not_attending = staffs(:two)
    not_attending.work_histories.where(work_date: Date.today).destroy_all

    results = RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    my_result = results.find { |r| r[:group].posts.include?(my_post) }
    assert my_result, "作成したポストに対応する時間割グループが見つかること"
    assert my_result[:success]

    assigned_staff_ids = my_result[:group].schedule_slots.pluck(:staff_id).uniq

    assert_includes assigned_staff_ids, attending.id
    assert_not_includes assigned_staff_ids, not_attending.id
  end

  test "call_grouped_by_code returns an empty array when nobody is attending today" do
    WorkHistory.where(work_date: Date.today).destroy_all

    assert_equal [], RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
  end
end
