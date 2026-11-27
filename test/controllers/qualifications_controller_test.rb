require "test_helper"

class QualificationsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "資格を追加・名前変更・削除できる" do
    get qualifications_path
    assert_response :success

    assert_difference("Qualification.count", 1) do
      post qualifications_path, params: { qualification: { name: "施設警備2級" } }
    end
    qualification = Qualification.last
    assert_redirected_to qualifications_path

    patch qualification_path(qualification), params: { qualification: { name: "施設警備1級" } }
    assert_equal "施設警備1級", qualification.reload.name

    assert_difference("Qualification.count", -1) { delete qualification_path(qualification) }
  end

  test "スタッフの資格と、配置場所の必要人数をフォームから保存できる" do
    qualification = Qualification.create!(name: "交通誘導2級")
    staff = staffs(:one)
    patch staff_path(staff), params: { staff: { name: staff.name, qualification_ids: [ "", qualification.id ] } }
    assert_equal [ qualification ], staff.reload.qualifications.to_a

    target = posts(:one)
    get edit_post_path(target)
    assert_response :success
    patch post_path(target), params: { post: { name: target.name, rotation_type: "single_post",
      post_qualification_requirements_attributes: { "0" => { qualification_id: qualification.id, required_count: 2 } } } }
    assert_equal [ [ qualification.id, 2 ] ], target.reload.post_qualification_requirements.pluck(:qualification_id, :required_count)
  end

  test "配置の画面と時間割ボードに、資格者の過不足を表示する" do
    qualification = Qualification.create!(name: "施設警備2級")
    target = Post.create!(name: "資格表示ポスト", required_count: 1, rotation_type: "single_post")
    target.post_activations.create!(active_date: Date.current)
    target.post_qualification_requirements.create!(qualification:, required_count: 1)
    staff = Staff.create!(name: "資格なしさん", staff_type: "アルバイト")
    staff.work_histories.create!(work_date: Date.current)

    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path
    assert_match "施設警備2級: 0/1名", response.body

    post generate_by_code_rotation_groups_path
    get board_rotation_groups_path
    assert_response :success
    # 時間割の画面では、コマごとに資格者がいない時間と配置場所を出す
    assert_match "08:00〜17:00 の「資格表示ポスト」（必要な資格: 施設警備2級）に資格者がいません", response.body
  end
end
