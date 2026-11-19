require "application_system_test_case"

# 時間割の［編集する］の操作を、本物のブラウザで1回ずつ試す(画面の JS・フォームからサーバーまで届いて、表が変わること)。
# 編集は人ごとの表が基本: マスを押して例外配置(元の配置場所を埋めるか空けたままか)・2人のマスの入れ替え・
# 名前を2人押して1日の入れ替え・時刻のマスの分数。「見る」のときの案内・配置場所の時間割へのリンク。
# 班ごとの画面(場所ごとの表)の名札の入れ替え・✎ も残っているので、それも1回ずつ。
# 見た目(クラス名・入れ子)を変えたときに、操作が黙って届かなくなるのを防ぐ
class ScheduleEditingTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    # ログインした直後に開く現場(ApplicationController#set_site と同じ決め方)に、班・配置場所・スタッフを作る
    Current.site = @user.accessible_sites.order(:id).first
    @date = Date.current
    ScheduleSlot.delete_all
    @gate = post_named("正面ゲート")
    @desk = post_named("受付")
    @group = RotationGroup.create!(name: "正面", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    @group.post_ids = [ @gate.id, @desk.id ]
    @staffs = %w[伊藤 鈴木 高橋].map { |n| Staff.create!(name: n) }
    @group.set_staffs_on!(@date, @staffs.map(&:id))
    RotationScheduleGenerator.new(@group, date: @date).call

    log_in_as @user
  end

  def post_named(name)
    Post.create!(name:, rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def slot_at(time, post: nil, type: :duty)
    @group.slots_on(@date).find_by!(start_time: Time.zone.parse(time), post:, slot_type: type)
  end

  def start_editing
    click_button "編集する", match: :first if page.has_css?(".schedule-page.is-viewing")
    assert_selector ".schedule-page.is-editing"
  end

  def cell(slot) = find("td.person-cell-editable[data-edit-slot-id='#{slot.id}']")
  def tag(slot) = find("li.place-tag[data-slot-id='#{slot.id}']")

  # ---- 人ごとの表(時間割の画面の基本) ----

  test "人ごとの表で、マスを押してそのコマだけ休憩にでき、元の配置場所に誰かが代わりに配置につくか選べる" do
    gate8 = slot_at("08:00", post: @gate)
    visit board_rotation_groups_path
    start_editing

    cell(gate8).click
    within ".person-edit-panel" do
      assert_text "#{gate8.staff.name}さん 08:00〜09:00 正面ゲート"
      assert_text "元の配置場所（正面ゲート）は"
      choose "誰かが代わりに配置につく"
      find("select[name=post_id]").select("休憩にする")
      click_button "このコマを変える"
    end

    assert_selector "td .person-cell-override", text: "例外"
    override = @group.overrides_on(@date).find_by!(staff: gate8.staff)
    assert override.rest?
    assert_equal true, override.fill_original
    assert_current_path board_rotation_groups_path(view: "person")
  end

  test "人ごとの表で、2人のマスを押すとその時間の担当が入れ替わる" do
    gate8 = slot_at("08:00", post: @gate)
    desk8 = slot_at("08:00", post: @desk)
    visit board_rotation_groups_path
    start_editing

    cell(gate8).click
    assert_selector "td.tap-swap-selected[data-edit-slot-id='#{gate8.id}']"
    cell(desk8).click

    # 読み込み直したあと、正面ゲートのコマは受付だった人の列に出る
    assert_selector "td[data-edit-slot-id='#{gate8.id}'][data-edit-staff-id='#{desk8.staff_id}']"
    assert_equal desk8.staff_id, gate8.reload.staff_id
  end

  test "人ごとの表で、名前を2人押すと2人の1日の担当が丸ごと入れ替わる" do
    gate8 = slot_at("08:00", post: @gate)
    a = gate8.staff
    b = slot_at("08:00", post: @desk).staff
    visit board_rotation_groups_path
    start_editing

    find("th.person-staff[data-staff-id='#{a.id}']").click
    accept_confirm { find("th.person-staff[data-staff-id='#{b.id}']").click }

    assert_selector "td[data-edit-slot-id='#{gate8.id}'][data-edit-staff-id='#{b.id}']"
    assert_equal b.id, gate8.reload.staff_id
  end

  test "人ごとの表で、時刻のマスの分数を変えると、そのコマだけ交代の間隔が変わる" do
    visit board_rotation_groups_path
    start_editing
    assert_no_selector ".person-time-start", text: "08:30"

    # 時刻のマスを押すと、その時刻から始まるコマの長さの欄が下に出る
    find("th.person-time-editable[data-edit-time='08:00']").click
    within ".person-time-panel" do
      assert_text "08:00 から始まるコマの長さ"
      find("input[name=slot_duration_minutes]").fill_in(with: "30")
      find(".time-slot-edit-form button[type=submit]").click
    end

    assert_selector ".person-time-start", text: "08:30"
  end

  test "見ているときにマスを押すと［編集する］を案内し、配置場所の名前を押すとその配置場所の時間割が出る" do
    gate8 = slot_at("08:00", post: @gate)
    visit board_rotation_groups_path
    assert_selector ".schedule-page.is-viewing"

    cell(gate8).find(".person-cell-minutes, .person-cell-label", match: :first)
    page.execute_script("arguments[0].click()", cell(gate8).native) # マスの名前の外を押す
    assert_selector ".edit-hint-toast", text: "配置を変えたり入れ替えたりするには［編集する］を押してください"
    assert_no_selector ".person-edit-panel:not([hidden])"

    cell(gate8).click_link("正面ゲート")
    assert_selector ".post-board-title", text: "正面ゲートの時間割"
    assert_selector ".post-board-name", text: gate8.staff.name
    assert_no_selector ".schedule-edit-toggle"
    click_link "人ごとの表へ戻る"
    assert_selector ".person-table"
  end

  test "人ごとの表で、違う時刻のマスは入れ替えの相手にならず、［編集を終える］で選びと欄が消える" do
    gate8 = slot_at("08:00", post: @gate)
    other9 = @group.slots_on(@date).where(start_time: Time.zone.parse("09:00")).where.not(staff_id: gate8.staff_id).first
    visit board_rotation_groups_path
    start_editing

    cell(gate8).click
    cell(other9).click
    assert_selector ".edit-hint-toast", text: "入れ替えられるのは、同じ時刻（08:00）のマスどうしです"
    assert_selector "td.tap-swap-selected[data-edit-slot-id='#{gate8.id}']"

    click_button "編集を終える", match: :first
    click_button "編集する", match: :first
    assert_no_selector ".tap-swap-selected"
    assert_no_selector ".person-edit-panel:not([hidden])"
    # 前の選びが残っていないので、次に押したマスは入れ替えではなく選ぶだけ
    cell(other9).click
    assert_selector ".person-edit-panel:not([hidden])"
    assert_equal gate8.staff_id, gate8.reload.staff_id
  end

  test "夜勤の翌日のマスでも、例外配置と入れ替えができる" do
    night_post = post_named("夜間ゲート")
    night = RotationGroup.create!(name: "夜勤", rotation_type: "single_post", start_time: Time.zone.parse("22:00"),
                                  end_time: Time.zone.parse("02:00"), slot_duration_minutes: 60)
    night.post_ids = [ night_post.id ]
    sleepers = %w[夜勤一郎 夜勤二郎].map { |n| Staff.create!(name: n) }
    night.set_staffs_on!(@date, sleepers.map(&:id))
    RotationScheduleGenerator.new(night, date: @date).call
    late = night.slots_on(@date).select { |s| s.start_label == "翌00:00" }
    duty = late.find(&:duty?)
    rest = late.find(&:rest?)

    visit board_rotation_groups_path
    start_editing
    cell(duty).click
    cell(rest).click
    assert_selector "td[data-edit-slot-id='#{duty.id}'][data-edit-staff-id='#{rest.staff_id}']"
    assert_equal rest.staff_id, duty.reload.staff_id

    cell(duty.reload).click
    within ".person-edit-panel" do
      assert_text "翌00:00〜翌01:00"
      find("select[name=post_id]").select("休憩にする")
      click_button "このコマを変える"
    end
    assert_selector "td .person-cell-override", text: "例外"
    override = night.overrides_on(@date).find_by!(staff_id: rest.staff_id)
    assert override.rest?
    assert override.next_day
  end

  # ---- 班ごとの画面(場所ごとの表)。こちらの編集も残す ----

  test "班ごとの画面で、名札を押して相手の名札を押すと入れ替わる" do
    gate8 = slot_at("08:00", post: @gate)
    desk8 = slot_at("08:00", post: @desk)
    visit rotation_group_path(@group)
    start_editing

    tag(gate8).click
    assert_selector "li.place-tag.tap-swap-selected[data-slot-id='#{gate8.id}']"
    tag(desk8).click

    assert_selector "li.place-tag[data-slot-id='#{gate8.id}'][data-staff-id='#{desk8.staff_id}']"
    assert_equal desk8.staff_id, gate8.reload.staff_id
  end

  test "班ごとの画面で、名札の ✎ から、元の配置場所を空けたままにして休憩にできる" do
    gate8 = slot_at("08:00", post: @gate)
    visit rotation_group_path(@group)
    start_editing

    within tag(gate8) do
      find(".override-editor summary").click
      choose "この時間は誰も配置につかない"
      find("select[name=post_id]").select("休憩にする")
    end

    assert_selector "li.place-tag-override[data-staff-id='#{gate8.staff_id}'] .place-override-mark", text: "例外"
    override = @group.overrides_on(@date).find_by!(staff: gate8.staff)
    assert override.rest?
    assert_equal false, override.fill_original
  end
end
