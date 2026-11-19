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
    # 2人の1日の入れ替え
    assert_select "ul[data-controller=drag][data-drag-mode-value=swap_staff] > li.matrix-person[data-staff-id][data-staff-name][data-action='click->tap-swap#pickStaff']", 2
    # ✎ からの例外配置(選ぶとすぐ送る)
    assert_select "li.place-tag .override-editor form[action='#{set_staff_override_rotation_group_path(group)}']", 4 do
      assert_select "select[name=post_id][onchange]"
      assert_select "input[name=staff_id]"
      assert_select "input[name=start_time]"
    end
    # 持ち場の名札の ✎ では、元の配置場所を埋めるか空けたままにするかも選べる(どちらも選ばなければ送らず、今までどおり)
    assert_select "li.place-tag .override-editor form", 4 do |forms|
      duty = forms.select { |form| form.at_css("input[name=fill_original]") }
      assert_equal 2, duty.size
      duty.each do |form|
        assert_match "元の配置場所（正面ゲート）は", form.at_css("legend").text
        assert_equal %w[1 0], form.css("input[type=radio][name=fill_original]").map { |r| r["value"] }
        assert_nil form.at_css("input[name=fill_original][checked]")
      end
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
      assert_select "td[data-edit-slot-id='#{slot.id}'][data-edit-staff-id='#{slot.staff_id}'][data-edit-start='08:00'][data-edit-fill='1']" \
                    "[data-edit-origin='正面ゲート'][data-edit-url='#{set_staff_override_rotation_group_path(@group)}']"
      # 休憩のマス(例外なし)では、埋めるか空けたままかは出さない
      rest = @group.schedule_slots.find_by(start_time: Time.zone.parse("08:00"), slot_type: :rest)
      assert_select "td[data-edit-slot-id='#{rest.id}'][data-edit-fill='0']"
      # 時刻のマスを押すと、その時刻から始まるコマの長さの欄(中身は template。マスの中には出さない)
      assert_select "th.person-time-editable[data-action='click->person-edit#pickTime'][data-edit-time='08:00'] template.person-time-forms", 1
      assert_select ".person-time-panel.edit-only[hidden][data-person-edit-target=timePanel]"
      assert_select ".person-edit-panel.edit-only[hidden][data-person-edit-target=panel]" do
        assert_select "form.person-edit-form" do
          assert_select "input[name=_method][value=patch]", 1
          assert_select "input[name=staff_id]"
          assert_select "input[name=start_time]"
          assert_select "input[name=return_to][value=?]", board_rotation_groups_path(view: "person")
          assert_select "input[type=radio][name=fill_original]", 2
          assert_select "select[name=post_id] option[value=rest]", text: "休憩にする"
          assert_select "select[name=post_id] option[value=standby]", text: "待機にする"
          assert_select "button[type=submit]", text: "このコマを変える"
        end
      end
    end
  end

  test "人ごとの表で、例外配置のコマには「例外」の印と今の例外の値が付き、休憩に移したあとも埋めるか空けたままかを選び直せる" do
    slot = @group.schedule_slots.find_by!(start_time: Time.zone.parse("08:00"), slot_type: :rest)
    @group.schedule_overrides.create!(staff: slot.staff, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest, fill_original: false)

    get board_rotation_groups_url(view: "person")
    # 例外で移したマスは、元の配置場所の名前を出さない(今の配置は移し先なので)
    assert_select "td[data-edit-slot-id='#{slot.id}'][data-edit-current=rest][data-edit-fill='1'][data-edit-fill-value='0'][data-edit-origin='']" do
      assert_select ".person-cell-override", text: "例外"
    end
  end

  test "休憩回しを共有する班で、ほかの班の表に入った例外のコマにも印が付き、送り先は例外のある班" do
    other_post = Post.create!(name: "東門", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    other = RotationGroup.create!(name: "東", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60).tap { |g| g.posts << other_post }
    moved = @group.schedule_slots.find_by!(start_time: Time.zone.parse("08:00"), slot_type: :rest)
    # 正面の班の例外で東門へ移した人のコマは、東の班の表に入っている
    @group.schedule_overrides.create!(staff: moved.staff, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :duty, post: other_post)
    moved.update!(rotation_group: other, post: other_post, slot_type: :duty)

    get board_rotation_groups_url(view: "person")
    assert_select "td[data-edit-slot-id='#{moved.id}'][data-edit-current='#{other_post.id}'][data-edit-url='#{set_staff_override_rotation_group_path(@group)}']" do
      assert_select ".person-cell-override", text: "例外"
    end

    get board_rotation_groups_url(view: "place")
    assert_select "#rotation-board-#{other.id} li.place-tag-override[data-slot-id='#{moved.id}'] form[action='#{set_staff_override_rotation_group_path(@group)}']"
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

  test "配置場所の時間割で、人が足りない時間は「空き」、「空けたまま」の例外で抜けた時間は「この時間は不要」" do
    @gate.update!(required_count: 2)
    get board_rotation_groups_url(post_id: @gate.id)
    assert_select ".post-board .place-gap", text: "空き", count: 2

    on8 = @group.schedule_slots.find_by!(start_time: Time.zone.parse("08:00"), slot_type: :duty)
    @group.schedule_overrides.create!(staff: on8.staff, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest, fill_original: false)
    on8.update!(slot_type: :rest, post: nil)
    get board_rotation_groups_url(post_id: @gate.id)
    rows = css_select(".post-board-table tbody tr")
    assert_equal "08:00", rows.first.at_css(".person-time-start").text.strip
    assert_select rows.first, ".post-board-closed", text: "（この時間は不要）"
    assert_select rows.first, ".place-gap", count: 0
    assert_select rows.last, ".place-gap", text: "空き"
  end

  test "班ごとの画面の ✎: 休憩に移したあとも埋めるか空けたままかを選び直せ、元の配置場所の名前は出さない" do
    rest = @group.schedule_slots.find_by!(start_time: Time.zone.parse("08:00"), slot_type: :rest)
    @group.schedule_overrides.create!(staff: rest.staff, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest, fill_original: true)

    get rotation_group_url(@group)
    assert_select "li.place-tag[data-slot-id='#{rest.id}'] .override-form" do
      assert_select "legend", text: "元の配置場所は"
      assert_select "input[name=fill_original][value='1'][checked]"
    end
  end

  test "すべての班の時間割［場所ごと］に、直すための道具がそろっている" do
    get board_rotation_groups_url(view: "place")
    assert_response :success
    assert_edit_controls(@group)
  end
end
