require "test_helper"

# 時間割の画面の見せ方。
# - 全部の班の時間割は「人ごと」(初め)と「場所ごと」を切り替えられ、選んだ方を覚える
# - 人ごとの表: 縦 = 全部の班のコマの境目をまとめた時刻、横 = スタッフ全員。1行に1マス(続く同じコマも縦につなげない)
# - 場所ごと・班ごとの表: 直す道具は edit-only(［編集する］を押したときだけ出す。schedule_edit_controller.js)
# - 今の時刻を含むコマ(行)の色は、今日(と夜勤が続く前の日)の表にだけ付ける
# - 共有リンクのカードの一言は、作る前と後で変わる
class ScheduleViewsTest < ActionDispatch::IntegrationTest
  setup do
    @date = Date.current
    ScheduleSlot.delete_all # fixture のコマは除いて見る
    @day = group("昼の門", "08:00", "10:00", 30, %w[昼一 昼二])
    @gate = group("荷物検査", "08:00", "10:00", 45, %w[検査一 検査二])
    @night = group("夜勤口", "22:00", "02:00", 60, %w[夜一 夜二])
    sign_in_as users(:one)
  end

  def group(name, from, to, minutes, staff_names)
    post = Post.create!(name: "#{name}の場所", rotation_type: "single_post", required_count: 1)
    post.post_activations.create!(active_date: @date)
    group = RotationGroup.create!(name:, rotation_type: "single_post", start_time: Time.zone.parse(from),
                                  end_time: Time.zone.parse(to), slot_duration_minutes: minutes)
    group.posts << post
    staffs = staff_names.map { |n| Staff.create!(name: n) }
    group.set_staffs_on!(@date, staffs.map(&:id))
    RotationScheduleGenerator.new(group, date: @date).call
    group
  end

  test "時間割は「人ごと」が基本。切り替えのボタンは出さず、場所ごとの表は ?view=place のときだけ" do
    get board_rotation_groups_url
    assert_response :success
    assert_select ".view-switch", count: 0
    assert_select ".person-table"
    assert_select ".matrix-board", count: 0
    # 人ごとの表も［編集する］で編集できる(マスを押して配置を変える・2人のマスで入れ替える。ドラッグはしない)
    assert_select ".schedule-page[data-controller='schedule-edit']"
    assert_select "button.schedule-edit-toggle[hidden][aria-pressed=false]", count: 1, text: "編集する"
    assert_select ".person-board[data-controller~=person-edit][data-controller~=tap-swap]"
    assert_select ".person-table td.person-cell-editable[data-action='click->person-edit#pick'][data-edit-slot-id]", minimum: 1
    assert_select ".person-table [data-controller~=drag]", count: 0

    get board_rotation_groups_url(view: "place")
    assert_select ".matrix-board", count: 3
    assert_select ".board-toolbar a.back-link[href=?]", board_rotation_groups_path, text: /人ごとの表へ戻る/

    # 選んだ見せ方は覚えない(次に開くと人ごと)
    get board_rotation_groups_url
    assert_select ".person-table"
    assert_select ".matrix-board", count: 0
  end

  test "人ごと: 交代の間隔が違う班と夜勤が混ざっても、時刻の行は全部の班の境目をまとめて順に並ぶ" do
    get board_rotation_groups_url(view: "person")
    times = css_select(".person-time-start").map { |e| e.text.strip }
    assert_equal %w[08:00 08:30 08:45 09:00 09:30 10:00 22:00 23:00 翌00:00 翌01:00], times
    assert_select ".person-time-end", text: "〜翌02:00"
  end

  test "人ごと: 列は場所ごとの表と同じ班の並び → 班の中の並び。見出しに班の名前、勤務の無い時間は1行ずつ空きのマス" do
    get board_rotation_groups_url(view: "place")
    place_groups = css_select(".matrix-board .header-main h2").map { |e| e.text.strip }

    get board_rotation_groups_url(view: "person")
    assert_equal place_groups, css_select(".person-group .person-group-name").map { |e| e.text.strip }
    assert_select ".person-group[colspan='2']", count: 3
    names = css_select(".person-staff-name").map { |e| e.text.strip }
    expected = place_groups.flat_map { |name| RotationGroup.find_by!(name:).staffs_on(@date).map(&:name).sort }
    assert_equal expected, names

    # 昼の門の人は 10:00〜翌02:00 の行に勤務が無く、行ごとに空きのマスが出る(マスを縦につなげない)
    rows = css_select(".person-table tbody tr")
    assert_equal "10:00", rows[5].at_css(".person-time-start").text.strip
    rows[5..].each { |row| assert_select row, "td.person-cell-none", minimum: 2 }
    assert_select ".person-table td[rowspan]", count: 0
    # どの行も、時刻のマスのほかに人の数だけマスがある
    rows.each { |row| assert_equal names.size, row.css("td").size }
  end

  test "人ごと: 続けて同じ休憩は1行ずつ「休憩」をくり返し、長さ「60分」は続きの最初の行だけに出す" do
    staff = @day.staffs_on(@date).first
    slots = @day.slots_on(@date).where(staff:).order(:start_time).to_a
    slots.first(2).each { |slot| slot.update!(slot_type: :rest, post: nil) }

    get board_rotation_groups_url(view: "person")
    column = css_select(".person-staff").index { |th| th["data-staff-id"] == staff.id.to_s }
    # 08:00・08:30・08:45 の3行(荷物検査の45分の境目が間に入る)
    cells = css_select(".person-table tbody tr").first(3).map { |row| row.css("td")[column] }
    cells.each do |cell|
      assert_includes cell["class"], "cell-rest"
      assert_equal "休憩", cell.at_css(".person-cell-label").text.strip
      assert_match "08:00〜09:00", cell["title"]
    end
    assert_equal [ "60分", nil, nil ], cells.map { |cell| cell.at_css(".person-cell-minutes")&.text&.strip }
  end

  test "場所ごと・班ごと: 交代時間の入力・✎・設定のボタンは編集するときだけ出す印(edit-only)が付き、［編集する］は画面の上と各班の見出しの横" do
    get board_rotation_groups_url(view: "place")
    assert_select ".schedule-page[data-controller='schedule-edit']"
    groups = css_select(".matrix-board").size
    assert_select "button.schedule-edit-toggle.btn-navy[hidden][aria-pressed=false]", count: groups + 1, text: "編集する"
    assert_select ".matrix-board .matrix-title-row button.schedule-edit-toggle", count: groups
    assert_select ".schedule-edit-status", count: 1
    assert_select ".time-slot-edit-form:not(.edit-only)", count: 0
    assert_select ".override-editor:not(.edit-only)", count: 0
    assert_select ".matrix-board .header-actions:not(.edit-only)", count: 0
    assert_select ".hint-banner.edit-only"

    get rotation_group_url(@day)
    assert_select ".schedule-page[data-controller='schedule-edit']"
    assert_select "button.schedule-edit-toggle", count: 2
    assert_select ".time-slot-edit-form.edit-only", minimum: 1
    assert_select ".override-editor.edit-only", minimum: 1
  end

  test "今のコマ: 今日の表にだけ仕組みが付き、行には勤務日の0時からの分(夜勤は翌日の分)が入る" do
    get board_rotation_groups_url(view: "person")
    assert_select ".now-layer[data-controller=now-slot][data-now-slot-day-start-value='#{ShiftClock.at(@date, 0).to_i * 1000}']"
    assert_select "tr[data-now-row][data-now-from='#{25 * 60}'][data-now-to='#{26 * 60}']"

    get rotation_group_url(@night)
    assert_select ".now-layer[data-controller=now-slot]"
    assert_select "tr[data-now-row][data-now-from='#{24 * 60}'][data-now-until='#{25 * 60}']"

    patch work_date_path, params: { date: (@date - 3).iso8601 }
    get board_rotation_groups_url(view: "person")
    assert_select "[data-controller=now-slot]", count: 0
  end

  test "今のコマ: 今が 8:40 なら、人ごとの表は 8:30〜8:45 の行、場所ごとの表は 8:30〜9:00 の行に印が付く(1行だけ)" do
    travel_to(ShiftClock.at(@date, 8 * 60 + 40)) do
      get board_rotation_groups_url(view: "person")
      assert_select "tr.is-now", count: 1
      assert_select "tr.is-now[aria-current=time][data-now-from='#{8 * 60 + 30}'][data-now-to='#{8 * 60 + 45}'] .person-time-start", text: "08:30"
      # マスは縦につながらないので、今の行のマスは全員分そろう(帯で途中が切れるマスが無い)
      assert_select "tr.is-now td", count: css_select(".person-staff").size

      get rotation_group_url(@day)
      assert_select "tr.is-now", count: 1
      assert_select "tr.is-now[data-now-from='#{8 * 60 + 30}'][data-now-to='#{9 * 60}'] .time-start", text: "08:30"

      # 交代の間隔が45分の班は 8:00〜8:45 の行
      get rotation_group_url(@gate)
      assert_select "tr.is-now[data-now-from='#{8 * 60}'][data-now-to='#{8 * 60 + 45}']"
    end
  end

  test "今のコマ: 夜勤は日をまたいでも前の日の表の翌朝の行に印が付き、表の時間の外・ほかの日の表には付かない" do
    # 次の日の 01:30 は、前の日(@date)に始まった夜勤の 翌01:00〜翌02:00 のコマ
    travel_to(ShiftClock.at(@date, 25 * 60 + 30)) do
      patch work_date_path, params: { date: @date.iso8601 }
      get rotation_group_url(@night)
      assert_select "tr.is-now[data-now-from='#{25 * 60}'][data-now-to='#{26 * 60}']", count: 1
      # 同じ日の昼の表は、もう終わっているので印は付かない
      get rotation_group_url(@day)
      assert_select "tr.is-now", count: 0
    end

    # 3日後に見ても、その日の表ではないので印は付かない
    travel_to(ShiftClock.at(@date + 3, 8 * 60 + 40)) do
      patch work_date_path, params: { date: @date.iso8601 }
      get board_rotation_groups_url(view: "person")
      assert_select "tr.is-now", count: 0
      assert_select "[data-controller=now-slot]", count: 0
    end
  end

  test "共有リンクのカード: 作る前は「作り、送りましょう」、作ったあとは「送ってください」と使える間の注意" do
    WorkDay.find_by(date: @date)&.update!(share_token: nil)
    get board_rotation_groups_url
    assert_select ".share-box-lead", text: "リンクを作り、LINEなどでスタッフに送りましょう。"
    assert_select ".share-box-note", count: 0

    post share_link_path
    get board_rotation_groups_url
    assert_select ".share-box-lead", text: "このリンクをLINEなどでスタッフに送ってください。"
    assert_select ".share-box-note", text: "このリンクは、作り直すまで使えます。作り直すと前のリンクは開けなくなります。"
    assert_no_match "送りましょう", css_select(".share-box").text
  end

  test "人ごと: 同じ人が同じ時間に2つの班に入っていると、黙って1つにせず「重なり」と両方の持ち場を出し、知らせにも出す" do
    staff = @day.staffs_on(@date).first
    other_post = @gate.posts.first
    ScheduleSlot.create!(rotation_group: @gate, staff:, post: other_post, slot_type: :duty, work_date: @date,
                         start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))

    get board_rotation_groups_url(view: "person")
    assert_select "td.person-cell-overlap", count: 1 do
      assert_select ".person-overlap-mark", text: "重なり"
      assert_select ".person-overlap-place", text: other_post.name
    end
    assert_select "#caution-overlaps .person-overlap-warning",
                  text: /#{staff.name}さんは、08:00〜08:30に.*（荷物検査）.*2つに入っています/
    # 直し方の行き先(場所ごとの表)へのリンク
    assert_select "#caution-overlaps .person-overlap-warning a[href=?]", board_rotation_groups_path(view: "place")
  end

  test "人ごと: 前の日の夜勤の続き(その日の表に無いコマ)は、空きにせず「前の日」と添えて薄く出す" do
    staff = @day.staffs_on(@date).first
    night_post = @night.posts.first
    # 前の日に始まった勤務が、この日の 10:00〜11:00 まで続く(昼の門の人は 10:00 から勤務が無い)
    ScheduleSlot.create!(rotation_group: @night, staff:, post: night_post, slot_type: :duty, work_date: @date - 1,
                         start_time: Time.zone.parse("10:00"), end_time: Time.zone.parse("11:00"), next_day: true)

    # 前の日の夜勤が終わる 11:00 より前に流すと、「いま動いている夜勤」として前の日の表が開くので、昼に固定する
    travel_to Time.zone.local(@date.year, @date.month, @date.day, 15, 0)
    get board_rotation_groups_url(view: "person")
    assert_select "td.person-cell-elsewhere", count: 1 do
      assert_select ".person-cell-label", text: night_post.name
      assert_select ".person-cell-group", text: "前の日"
    end
  end

  test "人ごとの表の下の「どの班にも入っていない出勤の人」は、ドラッグできないので取っ手を出さない" do
    loose = Staff.create!(name: "未配属さん")
    loose.work_histories.create!(work_date: @date)

    get board_rotation_groups_url(view: "person")
    assert_select ".unassigned-pool-list li", text: /未配属さん/ do
      assert_select ".grip", count: 0
    end
    assert_select ".unassigned-pool-list[data-controller]", count: 0

    get board_rotation_groups_url(view: "place")
    assert_select ".unassigned-pool-list[data-controller=drag] li .grip"
  end
end
