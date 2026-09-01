require "test_helper"

class RotationGroupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @post = Post.create!(name: "検証用ポスト", required_count: 1, rotation_type: "single_post")
    @staff1 = Staff.create!(name: "検証太郎", employee_number: "verify-1")
    @staff2 = Staff.create!(name: "検証花子", employee_number: "verify-2")

    @group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    @group.post_ids = [ @post.id ]
    @group.staff_ids = [ @staff1.id, @staff2.id ]

    RotationScheduleGenerator.new(@group).call
  end

  test "changing a slot's duration and then reverting it keeps later slots aligned with staff assigned" do
    # 08:00のコマを40分交代に変更
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 40 }
    assert_redirected_to @group

    # 基本の交代時間(30分)に戻す
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 30 }
    assert_redirected_to @group

    # 例外ルールがDB上もきちんと消えていること
    assert_equal 0, @group.rotation_group_time_rules.count

    # 30分刻みのコマ境界どおりにスロットが作り直されており、
    # どのスロットにもスタッフが割り当たっていること(名前が消えていないこと)
    slots = @group.schedule_slots.order(:start_time)
    expected_starts = [ "08:00", "08:30", "09:00", "09:30" ]

    assert_equal expected_starts, slots.map { |s| s.start_time.strftime("%H:%M") }.uniq
    assert slots.all? { |s| s.staff_id.present? }, "全てのスロットにスタッフが割り当たっていること"
  end
end
