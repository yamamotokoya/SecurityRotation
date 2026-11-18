require "test_helper"

# 時間割の［直す］の道具が画面にそろっているか(JS がつかむ data 属性・フォームの行き先)。
# 見た目を変えたときに、操作が黙って届かなくなるのを防ぐ。実際にブラウザで押す確かめは test/system/schedule_editing_test.rb
class ScheduleEditControlsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    ScheduleSlot.delete_all
    gate = Post.create!(name: "正面ゲート", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    @group = RotationGroup.create!(name: "正面", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60).tap { |g| g.posts << gate }
    ito, suzuki = %w[伊藤 鈴木].map { |n| Staff.create!(name: n) }
    { "08:00" => [ ito, suzuki ], "09:00" => [ suzuki, ito ] }.each do |from, (on, off)|
      to = (Time.zone.parse(from) + 1.hour).strftime("%H:%M")
      @group.schedule_slots.create!(staff: on, post: gate, slot_type: :duty, work_date: @date, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to))
      @group.schedule_slots.create!(staff: off, slot_type: :rest, work_date: @date, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to))
    end
  end

  def assert_edit_controls(group)
    # 見る/直すの切り替え
    assert_select ".schedule-page[data-controller~=schedule-edit]"
    assert_select "button[data-action='schedule-edit#toggle'][data-schedule-edit-target=toggle]", 1
    # 名札を押しての入れ替え・ドラッグ
    assert_select "#rotation-board-#{group.id}[data-controller~=tap-swap]"
    assert_select "ul[data-controller=drag][data-drag-mode-value=schedule_slot][data-rotation-group-id='#{group.id}']", minimum: 1
    assert_select "ul[data-drag-mode-value=schedule_slot] > li.place-tag[data-slot-id][data-staff-id][data-action='click->tap-swap#pickSlot']", 4
    # 2人の1日の入れ替え
    assert_select "ul[data-controller=drag][data-drag-mode-value=swap_staff] > li.matrix-person[data-staff-id][data-staff-name][data-action='click->tap-swap#pickStaff']", 2
    # ✎ からの例外配置(選ぶとすぐ送る)
    assert_select "li.place-tag .override-editor form[action='#{set_staff_override_rotation_group_path(group)}']", 4 do
      assert_select "select[name=post_id][onchange]"
      assert_select "input[name=staff_id]"
      assert_select "input[name=start_time]"
    end
    # 時刻のマスの分数(交代時間)の変更
    assert_select "form.time-slot-edit-form[action='#{update_time_slot_rotation_group_path(group)}']", 2 do
      assert_select "input[name=slot_duration_minutes]"
      assert_select "button[type=submit]"
    end
  end

  test "班ごとの時間割に、直すための道具がそろっている" do
    get rotation_group_url(@group)
    assert_response :success
    assert_edit_controls(@group)
  end

  test "すべての班の時間割［場所ごと］に、直すための道具がそろっている" do
    get board_rotation_groups_url(view: "place")
    assert_response :success
    assert_edit_controls(@group)
  end
end
