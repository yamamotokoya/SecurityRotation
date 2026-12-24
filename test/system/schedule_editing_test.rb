require "application_system_test_case"

# 時間割の［編集する］の操作を、本物のブラウザで1回ずつ試す(画面の JS・フォームからサーバーまで届いて、表が変わること)。
# 編集は人ごとの表が基本: マスを押すと小さな選択(slot_menu.js)が出る。「ほかの人と入れ替える」から同じ時刻の2人の入れ替え・
# 休憩にする・時刻のマスの分数。「見る」のときの案内・配置場所の時間割へのリンク。
# 班ごとの画面(場所ごとの表)の名札の入れ替えも1回。
# 名前(列の見出し)を2人押すと、2人の1日を丸ごと入れ替える(2026-11-27 に戻した)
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
    # 「見る」「編集」の印は JS が付ける。CI が遅いと既定の2秒で間に合わず、押さずに進んで落ちるので、付くまで待つ
    assert_selector ".schedule-page.is-viewing, .schedule-page.is-editing", wait: 10
    click_button "編集する", match: :first if page.has_css?(".schedule-page.is-viewing")
    assert_selector ".schedule-page.is-editing"
  end

  def cell(slot) = find("td.person-cell-editable[data-edit-slot-id='#{slot.id}']")
  def tag(slot) = find("li.place-tag[data-slot-id='#{slot.id}']")

  # ---- 人ごとの表(時間割の画面の基本) ----

  test "人ごとの表で、2人のマスを押すとその時間の担当が入れ替わる" do
    gate8 = slot_at("08:00", post: @gate)
    desk8 = slot_at("08:00", post: @desk)
    visit board_rotation_groups_path
    start_editing

    cell(gate8).click
    within(".slot-menu") { click_button "ほかの人と入れ替える" }
    assert_selector "td.tap-swap-selected[data-edit-slot-id='#{gate8.id}']"
    cell(desk8).click

    # 読み込み直したあと、正面ゲートのコマは受付だった人の列に出る
    assert_selector "td[data-edit-slot-id='#{gate8.id}'][data-edit-staff-id='#{desk8.staff_id}']"
    assert_equal desk8.staff_id, gate8.reload.staff_id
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
    within(".slot-menu") { click_button "ほかの人と入れ替える" }
    cell(other9).click
    assert_selector ".edit-hint-toast", text: "入れ替えられるのは、同じ時刻（08:00）のマスどうしです"
    assert_selector "td.tap-swap-selected[data-edit-slot-id='#{gate8.id}']"

    click_button "編集を終える", match: :first
    click_button "編集する", match: :first
    assert_no_selector ".tap-swap-selected"
    assert_no_selector ".person-edit-panel:not([hidden])"
    # 前の選びが残っていないので、次に押したマスは入れ替えではなく、小さな選択が出る
    cell(other9).click
    assert_selector ".slot-menu", text: "ほかの人と入れ替える"
    assert_equal gate8.staff_id, gate8.reload.staff_id
  end

  test "夜勤の翌日のマスでも、入れ替えと休憩への変更ができる" do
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
    within(".slot-menu") { click_button "ほかの人と入れ替える" }
    cell(rest).click
    assert_selector "td[data-edit-slot-id='#{duty.id}'][data-edit-staff-id='#{rest.staff_id}']"
    assert_equal rest.staff_id, duty.reload.staff_id

    cell(duty.reload).click
    within ".slot-menu" do
      assert_text "翌00:00〜翌01:00"
      click_button "休憩にする"
    end
    assert_selector "td .place-change-mark", text: "変更"
    assert ScheduleOverride.find_by!(staff_id: rest.staff_id).next_day
  end

  # ---- 班ごとの画面(場所ごとの表)。こちらの編集も残す ----

  test "班ごとの画面で、名札を押して相手の名札を押すと入れ替わる" do
    gate8 = slot_at("08:00", post: @gate)
    desk8 = slot_at("08:00", post: @desk)
    visit rotation_group_path(@group)
    start_editing

    tag(gate8).click
    within(".slot-menu") { click_button "ほかの人と入れ替える" }
    assert_selector "li.place-tag.tap-swap-selected[data-slot-id='#{gate8.id}']"
    tag(desk8).click

    assert_selector "li.place-tag[data-slot-id='#{gate8.id}'][data-staff-id='#{desk8.staff_id}']"
    assert_equal desk8.staff_id, gate8.reload.staff_id
  end

  test "班ごとの画面で、名札を押して休憩にすると「変更」の印が付き、元の配置場所は「（休憩で空き）」と出る" do
    gate8 = slot_at("08:00", post: @gate)
    visit rotation_group_path(@group)
    start_editing

    tag(gate8).click
    within(".slot-menu") { click_button "休憩にする" }

    assert_selector "li.place-tag-changed .place-change-mark", text: "変更"
    assert_selector ".post-board-closed", text: "（休憩で空き）"
    assert ScheduleOverride.find_by!(staff: gate8.staff).rest?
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

  # ---- 横に収まらない日の、ローテーションごとに分けた表(PersonBoardHelper の先頭の「表の分け方」) ----

  # 今の「正面」(3人)に、もう1つのローテーション「裏手」を足す
  def add_back_rotation(size)
    back = RotationGroup.create!(name: "裏手", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                 end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    @dock = post_named("搬入口")
    back.post_ids = [ @dock.id, post_named("駐車場").id ]
    back.set_staffs_on!(@date, (1..size).map { |i| Staff.create!(name: "裏手#{i}").id })
    RotationScheduleGenerator.new(back, date: @date).call
    back
  end

  test "分けた表でも、別の表の人のマス・名前と入れ替えられる" do
    back = add_back_rotation(9)
    gate8 = slot_at("08:00", post: @gate)
    dock8 = back.slots_on(@date).find_by!(start_time: Time.zone.parse("08:00"), post: @dock)
    gate_staff, dock_staff = gate8.staff_id, dock8.staff_id
    visit board_rotation_groups_path
    assert_selector ".person-section", count: 2
    start_editing

    cell(gate8).click
    within(".slot-menu") { click_button "ほかの人と入れ替える" }
    cell(dock8).click
    assert_selector "td[data-edit-slot-id='#{gate8.id}'][data-edit-staff-id='#{dock_staff}']"
    assert_equal gate_staff, dock8.reload.staff_id

    a, b = @group.slots_on(@date).pluck(:staff_id).uniq.find { |id| id != dock_staff }, back.slots_on(@date).pluck(:staff_id).uniq.find { |id| id != gate_staff }
    before = ScheduleSlot.where(work_date: @date, staff_id: b).pluck(:id).sort
    find("th.person-staff[data-staff-id='#{a}']").click
    accept_confirm { find("th.person-staff[data-staff-id='#{b}']").click }
    assert_selector "td[data-edit-slot-id='#{before.first}'][data-edit-staff-id='#{a}']"
    assert_equal before, ScheduleSlot.where(work_date: @date, staff_id: a).pluck(:id).sort
  end

  test "画面の幅に収まれば1枚の表、収まらなければ分けた表を出す" do
    add_back_rotation(5)
    visit board_rotation_groups_path
    assert_selector ".person-whole"
    assert_no_selector ".person-split"

    page.driver.browser.manage.window.resize_to(700, 900)
    assert_selector ".person-split"
    assert_no_selector ".person-whole"
  ensure
    page.driver.browser.manage.window.resize_to(1280, 900)
  end

  test "幅に入る小さな表は、PCでは横に並べ、スマホの幅では縦に並べる" do
    add_back_rotation(5)
    tops = "[...document.querySelectorAll('.person-section')].map(s => Math.round(s.getBoundingClientRect().top))"
    page.driver.browser.manage.window.resize_to(780, 900)
    visit board_rotation_groups_path
    assert_selector ".person-section", count: 2
    assert_equal 2, page.evaluate_script(tops).uniq.size, "2つ並べる幅が無ければ、次の段へ"

    south = RotationGroup.create!(name: "南側", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                      end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    south.post_ids = [ post_named("南門").id, post_named("南広場").id ]
    south.set_staffs_on!(@date, (1..3).map { |i| Staff.create!(name: "南側#{i}").id })
    RotationScheduleGenerator.new(south, date: @date).call
    page.driver.browser.manage.window.resize_to(1280, 900)
    visit board_rotation_groups_path
    assert_selector ".person-section", count: 3
    assert_operator page.evaluate_script(tops).uniq.size, :<, 3, "幅に入る表は同じ段に並ぶ"

    page.driver.browser.manage.window.resize_to(500, 900)
    assert_equal 3, page.evaluate_script(tops).uniq.size, "スマホの幅では1つずつ縦に"
  ensure
    page.driver.browser.manage.window.resize_to(1280, 900)
  end

  test "横に並んだ表は、始まる位置と時刻の行の高さがそろう" do
    # 名前が2行になる配置場所を入れて、行の高さがずれる形にする
    @gate.update!(name: "とても長い名前の正面ゲートのまわり")
    RotationScheduleGenerator.new(@group, date: @date).call
    add_back_rotation(4)
    %w[南側 北側].each do |name|
      group = RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                    end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
      group.post_ids = [ post_named("#{name}1").id, post_named("#{name}2").id ]
      group.set_staffs_on!(@date, (1..3).map { |i| Staff.create!(name: "#{name}の人#{i}").id })
      RotationScheduleGenerator.new(group, date: @date).call
    end
    visit board_rotation_groups_path
    assert_selector ".person-section", count: 4

    2.times do
      tables = page.evaluate_script(<<~JS)
        [...document.querySelectorAll(".person-section")].map(s => ({
          left: Math.round(s.getBoundingClientRect().left),
          width: Math.round(s.querySelector("table").getBoundingClientRect().width),
          right: Math.round(s.querySelector(".person-card").getBoundingClientRect().right),
          rows: [...s.querySelectorAll("table tr")].map(r => Math.round(r.getBoundingClientRect().top)) }))
      JS
      assert_equal tables[0]["left"], tables[2]["left"]
      assert_equal tables[1]["left"], tables[3]["left"], "上の段と下の段で、右の表の始まる位置が同じ"
      assert_operator tables[1]["left"], :>, tables[0]["left"]
      assert_equal 1, tables.map { |table| table["width"] }.uniq.size, "どの表も同じ幅"
      frame = page.evaluate_script("Math.round(document.querySelector('.person-tables').getBoundingClientRect().right)")
      assert_in_delta frame, tables[1]["right"], 1, "右の表は、右の端まで広がる"
      assert_equal tables[0]["rows"], tables[1]["rows"], "横に並んだ表で、時刻の行の位置が同じ"
      assert_equal tables[2]["rows"], tables[3]["rows"]
      start_editing # 編集に切り替えてもそろったまま
    end
  end
end
