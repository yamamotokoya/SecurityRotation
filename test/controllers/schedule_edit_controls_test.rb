require "test_helper"

# 時間割の［編集する］の道具が画面にそろっているか(JS がつかむ data 属性・フォームの行き先)。
# 見た目を変えたときに、操作が黙って届かなくなるのを防ぐ。実際にブラウザで押す確かめは test/system/schedule_editing_test.rb
class ScheduleEditControlsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    ScheduleSlot.delete_all
    @gate = gate = Post.create!(name: "正面ゲート", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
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
    # 見る/編集するの切り替え(画面の上と、班の見出しの横。どれを押しても同じ)
    assert_select ".schedule-page[data-controller~=schedule-edit]"
    assert_select "button[data-action='schedule-edit#toggle'][data-schedule-edit-target=toggle]", 2
    assert_select "#rotation-board-#{group.id} .matrix-title-row button[data-action='schedule-edit#toggle']", 1
    # 名札を押しての入れ替え・ドラッグ
    assert_select "#rotation-board-#{group.id}[data-controller~=tap-swap]"
    assert_select "ul[data-controller=drag][data-drag-mode-value=schedule_slot][data-rotation-group-id='#{group.id}']", minimum: 1
    assert_select "ul[data-drag-mode-value=schedule_slot] > li.place-tag[data-slot-id][data-staff-id][data-action='click->tap-swap#pickSlot']", 4
    # 2人の1日の入れ替え(「このローテーションの人」の名前を押す・ドラッグで重ねる)。✎(例外配置)は無い
    assert_select "ul[data-controller=drag][data-drag-mode-value=swap_staff] > li.matrix-person[data-staff-id][data-staff-name][data-action='click->tap-swap#pickStaff']", 2
    assert_select ".override-editor", 0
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

  test "人ごとの表に、編集するための道具(マスを押す・選ぶ欄)がそろっている" do
    get board_rotation_groups_url(view: "person")
    assert_response :success
    assert_select ".schedule-page[data-controller~=schedule-edit]"
    assert_select "button[data-action='schedule-edit#toggle']", 1
    # 表は1枚で出し、見出しの行は画面の上に貼り付ける(sticky_head_controller.js)
    assert_select ".person-scroll[data-controller=sticky-head] table thead"
    assert_select ".person-board[data-controller~=person-edit]" do
      # 2人 × 2コマ。休憩のマスも押せる
      assert_select "td.person-cell-editable[data-action='click->person-edit#pick']", 4
      slot = @group.schedule_slots.find_by(start_time: Time.zone.parse("08:00"), slot_type: :duty)
      assert_select "td[data-edit-slot-id='#{slot.id}'][data-edit-staff-id='#{slot.staff_id}'][data-edit-start='08:00'][data-edit-place='正面ゲート']"
      # 時刻のマスを押すと、その時刻から始まるコマの長さの欄(中身は template。マスの中には出さない)
      assert_select "th.person-time-editable[data-action='click->person-edit#pickTime'][data-edit-time='08:00'] template.person-time-forms", 1
      assert_select ".person-time-panel.edit-only[hidden][data-person-edit-target=timePanel]"
      # マスを押したときの欄は入れ替えの案内だけ(このコマだけ別の配置場所・休憩にする例外配置は 2026-11-26 に外した)
      assert_select ".person-edit-panel.edit-only[hidden][data-person-edit-target=panel]" do
        assert_select ".person-edit-hint", text: /同じ時刻のほかの人のマスを押すと、2人の担当を入れ替えます/
        assert_select "form", 0
      end
      # 名前(列の見出し)を2人押すと、2人の1日を丸ごと入れ替える(マスの選択は出さない)
      assert_select "th.person-staff[data-action='click->tap-swap#pickStaff'][data-rotation-group-id='#{@group.id}'][data-staff-name]", 2
    end
  end

  test "人ごとの表で配置場所の名前を押すと、その配置場所の時間割(縦に時刻・入る人)が出る。見るだけで、人ごとの表へ戻れる" do
    get board_rotation_groups_url
    assert_select "td.person-cell-editable a.person-cell-place[href=?]", board_rotation_groups_path(post_id: @gate.id, anchor: "post-board-title"), minimum: 2

    get board_rotation_groups_url(post_id: @gate.id)
    assert_response :success
    assert_select ".post-board .post-board-title", text: "正面ゲートの時間割"
    rows = css_select(".post-board-table tbody tr")
    assert_equal [ [ "08:00", "伊藤" ], [ "09:00", "鈴木" ] ],
                 rows.map { |tr| [ tr.at_css(".person-time-start").text.strip, tr.css(".post-board-name").map { |e| e.text.strip }.join("・") ] }
    assert_select ".post-board .place-gap", count: 0
    # 見るだけ: ［編集する］・人ごとの表・場所ごとの表は出さない。戻るリンク
    assert_select ".schedule-edit-toggle", count: 0
    assert_select ".post-board-card[data-controller=sticky-head] table thead"
    assert_select ".person-board, .matrix-board", count: 0
    assert_select ".board-toolbar a.back-link[href=?]", board_rotation_groups_path, text: /人ごとの表へ戻る/
  end

  test "配置場所の時間割で、人が足りない時間は「空き」、必要な時間の外は「この時間は不要」" do
    @gate.update!(required_count: 2)
    get board_rotation_groups_url(post_id: @gate.id)
    assert_select ".post-board .place-gap", text: "空き", count: 2

    @gate.update!(need_start: "09:00", need_end: "10:00")
    on8 = @group.schedule_slots.find_by!(start_time: Time.zone.parse("08:00"), slot_type: :duty)
    on8.update!(slot_type: :rest, post: nil)
    get board_rotation_groups_url(post_id: @gate.id)
    rows = css_select(".post-board-table tbody tr")
    assert_equal "08:00", rows.first.at_css(".person-time-start").text.strip
    assert_select rows.first, ".post-board-closed", text: "（この時間は不要）"
    assert_select rows.first, ".place-gap", count: 0
    assert_select rows.last, ".place-gap", text: "空き"
  end

  test "すべての班の時間割［場所ごと］に、直すための道具がそろっている" do
    get board_rotation_groups_url(view: "place")
    assert_response :success
    assert_edit_controls(@group)
  end
end
