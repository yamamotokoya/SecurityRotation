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

  test "board shows every rotation group's matrix on one page" do
    other_post = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "single_post")
    other_group = RotationGroup.create!(
      name: "検証グループ2",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    other_group.post_ids = [ other_post.id ]
    other_group.staff_ids = [ @staff1.id ]
    RotationScheduleGenerator.new(other_group).call

    get board_rotation_groups_url
    assert_response :success

    assert_select "##{dom_id_for_board(@group)}"
    assert_select "##{dom_id_for_board(other_group)}"
  end

  test "board shows today's date in the heading" do
    get board_rotation_groups_url
    assert_response :success

    expected_label = ApplicationController.helpers.japanese_date_label(Date.today)
    assert_select "h1", text: /#{Regexp.escape(expected_label)}の時間割/
  end

  test "generate_by_code redirects to the combined board page" do
    # call_grouped_by_code は本日出勤しているスタッフのみを対象にするため、出勤登録しておく
    @staff1.work_histories.create!(work_date: Date.today)
    @staff2.work_histories.create!(work_date: Date.today)

    post generate_by_code_rotation_groups_url

    assert_redirected_to board_rotation_groups_path
  end

  test "update_time_slot honors return_to so editing from the board page returns there" do
    patch update_time_slot_rotation_group_url(@group),
      params: { start_time: "08:00", slot_duration_minutes: 40, return_to: board_rotation_groups_path }

    assert_redirected_to board_rotation_groups_path
  end

  test "ng pairs are serialized in the { a:, b: } shape the drag JS expects" do
    staff_a = Staff.create!(name: "NG太郎", employee_number: "ng-1")
    staff_b = Staff.create!(name: "NG花子", employee_number: "ng-2")
    NgPair.create!(staff: staff_a, ng_staff: staff_b, reason: "テスト")

    get rotation_group_url(@group)
    assert_response :success

    board = css_select("##{dom_id_for_board(@group)}").first
    ng_pairs = JSON.parse(board["data-ng-pairs"])

    assert_includes ng_pairs, { "a" => staff_a.id, "b" => staff_b.id, "reason" => "テスト" }
  end

  private

  def dom_id_for_board(group)
    "rotation-board-#{group.id}"
  end
end
