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

  test "moving a post from single_post to a cycling group clears the old group's stale schedule" do
    RotationGroup.destroy_all
    Post.destroy_all
    post = Post.create!(name: "検証ゲート", required_count: 1, rotation_type: "single_post")

    staff1 = staffs(:one)
    staff1.work_histories.find_or_create_by!(work_date: Date.today)
    staff2 = staffs(:two)
    staff2.work_histories.find_or_create_by!(work_date: Date.today)

    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
    old_group = RotationGroup.find_by!(name: "検証ゲート")
    assert old_group.schedule_slots.exists?, "変更前は時間割が作られていること"

    # 単独交代 → 循環グループへ変更
    post.update!(rotation_type: "multi_post", rotation_group_code: "GATE_GROUP_A")
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    old_group.reload
    new_group = RotationGroup.find_by!(name: "GATE_GROUP_A")

    assert_empty old_group.posts, "古いグループにはもうポストが残っていないこと"
    assert_empty old_group.schedule_slots, "古いグループの幽霊のような待機/休憩枠も含めて時間割が消えていること"
    assert_includes new_group.posts, post
    assert new_group.schedule_slots.exists?, "新しいグループにだけ時間割が作られていること"
  end

  test "moving one post out of a multi-post cycling group only clears that post's slots" do
    RotationGroup.destroy_all
    Post.destroy_all
    post_a = Post.create!(name: "検証A門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_X")
    post_b = Post.create!(name: "検証B門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_X")

    staffs(:one).work_histories.find_or_create_by!(work_date: Date.today)
    staffs(:two).work_histories.find_or_create_by!(work_date: Date.today)

    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)
    group_x = RotationGroup.find_by!(name: "GROUP_X")

    post_b.update!(rotation_group_code: "GROUP_Y")
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    group_x.reload
    group_y = RotationGroup.find_by!(name: "GROUP_Y")

    assert_equal [ post_a ], group_x.posts.to_a
    assert_not group_x.schedule_slots.where(post_id: post_b.id).exists?, "移動したポストの古いコマが残っていないこと"
    assert_includes group_y.posts, post_b
  end
end
