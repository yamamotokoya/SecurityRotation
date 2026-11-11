require "test_helper"

# 班の回り方(rotation_style)の保存と、「配置場所は固定」で作った時間割の知らせ
class RotationStyleSettingsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    @posts = %w[検証D 検証E 検証F].map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "検証固定班", required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    @group = RotationGroup.create!(name: "検証固定班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = @posts.map(&:id)
  end

  test "時間割の設定で「配置場所は固定」を保存でき、既定は「複数の配置場所を回る」" do
    assert @group.rotate?

    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30, rotation_style: "stay" }
    }

    assert_redirected_to rotation_group_url(@group)
    assert @group.reload.stay?
  end

  test "一覧にない回り方は保存しない" do
    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30, rotation_style: "bogus" }
    }

    assert_response :unprocessable_entity
    assert @group.reload.rotate?
  end

  test "班の編集でも回り方を保存できる" do
    patch rotation_group_url(@group), params: {
      rotation_group: { name: "検証固定班", start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
                        rotation_style: "stay", post_ids: @posts.map(&:id) }
    }

    assert @group.reload.stay?
  end

  test "「配置場所は固定」で休憩回しがいないまま時間割を作ると、時間割の画面に知らせを渡す" do
    @group.update!(rotation_style: :stay)
    staffs = @posts.map { |post| Staff.create!(name: "#{post.name}の人").tap { |s| s.work_histories.create!(work_date: @date) } }
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: @posts.zip(staffs).to_h { |post, s| [ post.id.to_s, [ s.id ] ] })

    get board_rotation_groups_url

    assert_response :success
    assert(controller.instance_variable_get(:@stay_warnings).any? { |w| w.include?("休憩回しの人がいないため") })
  end

  test "班の「編集」で回り方を変えると、その日の時間割も作り直され、札と中身がそろう" do
    staffs = @posts.map { |post| Staff.create!(name: "#{post.name}の人").tap { |s| s.work_histories.create!(work_date: @date) } }
    reliever = Staff.create!(name: "検証休憩回し").tap { |s| s.work_histories.create!(work_date: @date) }
    assignments = @posts.zip(staffs).to_h { |post, s| [ post.id.to_s, [ s.id ] ] }
    WorkDay.for(@date).update!(assignments:, unassigned_staff_ids: [ reliever.id ])
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments:)
    assert(staffs.any? { |s| ScheduleSlot.where(work_date: @date, staff: s, slot_type: :duty).distinct.count(:post_id) > 1 }, "はじめは回る")

    patch rotation_group_url(@group), params: {
      rotation_group: { name: "検証固定班", start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
                        rotation_style: "stay", post_ids: @posts.map(&:id) }
    }

    @posts.zip(staffs).each do |post, s|
      assert_equal [ post.id ], ScheduleSlot.where(work_date: @date, staff: s, slot_type: :duty).distinct.pluck(:post_id), "#{s.name}は動かない"
    end
    assert SharedReliefScheduler.stay_record_for(@group, @date)
  end
end
