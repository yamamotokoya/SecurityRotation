require "test_helper"

# 「配置場所は固定」の班(②)の、自動配置画面と時間割の画面での見え方
class StayRotationScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
  end

  def stay_group(code, names, style: :stay)
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", rotation_style: style, start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("12:00"), slot_duration_minutes: 30)
    posts
  end

  def staff(name, grade: nil)
    Staff.create!(name:, grade_override: grade).tap { |s| s.work_histories.create!(work_date: @date) }
  end

  test "自動配置画面: ②の班に「休憩回しが順に入る」が出て、休憩回しの人の行き先に班名が出る" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    keepers = [ staff("持ち場1"), staff("持ち場2") ]
    reliever = staff("回し1")
    WorkDay.create!(site: sites(:one), date: @date, assignments: { gate.id.to_s => [ keepers[0].id ], lot.id.to_s => [ keepers[1].id ] },
                    unassigned_staff_ids: [ reliever.id ])

    get rotation_url
    assert_response :success
    assert_select ".cluster-card .cluster-header .pill-stay", 0
    assert_select ".cluster-card .cluster-status", text: /2カ所に休憩回しが順に入る/
    assert_select ".standby-pool li", text: /回し1/ do
      assert_select ".standby-destination", text: "休憩回し（「固定西」に順に入る）"
    end
    assert_no_match "の休憩に入る）", response.body
  end

  test "自動配置画面: ②の班が2まとまりあると、行き先は「か」で並べる" do
    assert_equal "休憩回し（「D・E」「F」か「G」「H」に順に入る）",
                 ApplicationController.helpers.stay_relief_destination([ [ "D・E", "F" ], %w[G H] ])
    assert_equal "休憩回し（「A」「B」ほか2つに順に入る）",
                 ApplicationController.helpers.stay_relief_destination([ %w[A B C D] ])
  end

  test "休憩回しを共有するまとまりが2つあると、行き先は「か」で並べる" do
    assert_equal "休憩回し（「A」「B」か「正門」「C」の休憩に入る）",
                 ApplicationController.helpers.shared_relief_destination([ %w[A B], %w[正門 C] ])
    assert_equal "休憩回し", ApplicationController.helpers.shared_relief_destination([])
  end

  test "①の班の休憩回しの行き先は、休憩回しを共有するまとまりの名前で出す" do
    sites(:one).update!(shared_relief: true)
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) } }
    staffs = [ staff("回る1"), staff("回る2"), staff("回る3") ]
    WorkDay.create!(site: sites(:one), date: @date, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: [ staffs[2].id ])

    get rotation_url
    assert_select ".standby-destination", text: "休憩回し（「単独A」「単独B」の休憩に入る）"
    assert_select ".pill-stay", 0
  end

  test "②の班では、重要でない配置場所に張り付く D の人は「交代で入ります」と知らせない" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    gate.update!(important: true)
    holder = staff("ゲート担当")
    careful = staff("大川", grade: "D")
    WorkDay.create!(site: sites(:one), date: @date, assignments: { gate.id.to_s => [ holder.id ], lot.id.to_s => [ careful.id ] })

    get rotation_url
    assert_no_match "交代で入ります", response.body
    assert_no_match "大川さんが", response.body
    assert_select "[data-post-card='#{lot.id}'] .pill-warn", text: "任せ方を確かめる", count: 0
  end

  test "②の班の重要な配置場所に D の人がいれば、その配置場所だけを出して知らせる" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    gate.update!(important: true)
    careful = staff("大川", grade: "D")
    other = staff("駐車場担当")
    WorkDay.create!(site: sites(:one), date: @date, assignments: { gate.id.to_s => [ careful.id ], lot.id.to_s => [ other.id ] })

    get rotation_url
    assert_select ".caution-list", text: /「固定西」のローテーション（配置場所は固定）の重要な配置場所「正面ゲート」に、要注意（D）の大川さんが入ります。/
    assert_select "[data-post-card='#{gate.id}'] .pill-warn", text: "任せ方を確かめる"
  end

  test "②の班の休憩回しに D の人がいて、重要な配置場所があれば知らせる" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    gate.update!(important: true)
    keepers = [ staff("持ち場1"), staff("持ち場2") ]
    careful = staff("大川", grade: "D")
    WorkDay.create!(site: sites(:one), date: @date, assignments: { gate.id.to_s => [ keepers[0].id ], lot.id.to_s => [ keepers[1].id ] },
                    unassigned_staff_ids: [ careful.id ])

    get rotation_url
    assert_select ".caution-list", text: /「固定西」のローテーション（配置場所は固定）には重要な配置場所「正面ゲート」があり、要注意（D）の大川さんが休憩回しで入ります。/
    assert_no_match "交代で入ります", response.body
  end

  test "時間割の画面: ②の班の知らせが既存の警告と同じ見た目で出て、無ければ出ない" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    keepers = [ staff("持ち場1"), staff("持ち場2") ]
    # 休憩回しの人がいない
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: { gate.id.to_s => [ keepers[0].id ], lot.id.to_s => [ keepers[1].id ] })
    group = RotationGroup.find_by!(name: "固定西")

    get board_rotation_groups_url
    assert_select ".rest-warning.rest-unshared", text: /休憩回しの人がいないため休憩が入りません/
    get rotation_group_url(group)
    assert_select ".rest-warning.rest-unshared", text: /休憩回しの人がいないため休憩が入りません/

    group.update!(rotation_style: :rotate)
    get board_rotation_groups_url
    assert_no_match "「配置場所は固定」の班について", response.body
  end

  test "時間割の表: 横は②の班の配置場所と「休憩」。休憩回しの人は「この班の人」の最後に札つきで並び、持ち場の人が休むコマにはその配置場所のマスに名前が出る" do
    west = stay_group("固定西", %w[正面ゲート 駐車場])
    east = stay_group("固定東", %w[東門 搬入口])
    keepers = (west + east).to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    reliever = staff("あ回し") # 名前順なら先頭に来る人
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] })
    group = RotationGroup.find_by!(name: "固定西")
    assert ScheduleSlot.where(work_date: @date, staff: reliever, rotation_group: group).exists?, "前提: 休憩回しの人が固定西にも入る"

    get rotation_group_url(group)
    assert_equal %w[正面ゲート 駐車場 休憩], css_select("th.place-col-head .place-col-name").map { |th| th.text.strip }
    people = css_select(".matrix-person .matrix-person-name").map { |el| el.text.strip }
    assert_equal "あ回し", people.last, "休憩回しの人は最後"
    assert_select ".matrix-person .staff-relief-tag", count: 1, text: "休憩回し"

    # 休憩回しの人が入っているコマは、その配置場所の列のマスに名前が出る(札の下線つき)
    relief_slot = ScheduleSlot.where(work_date: @date, staff: reliever, rotation_group: group).where.not(post_id: nil).first
    column = css_select("th.place-col-head").index { |th| th["data-column-key"] == relief_slot.post_id.to_s }
    row = css_select(".place-matrix-table tbody tr").find { |tr| tr.at_css(".time-start").text.strip == relief_slot.start_label }
    assert_equal "あ回し", row.css("td")[column].at_css("li.place-tag-reliever .slot-name").text.strip
    # 持ち場の人はその時間「休憩」の列に出る
    keeper = keepers[relief_slot.post]
    rest_column = css_select("th.place-col-head").index { |th| th["data-column-key"] == "standby:rest" }
    assert_includes row.css("td")[rest_column].css(".slot-name").map { |el| el.text.strip }, keeper.name
    # ほかの班の時間はこの向きの表には出さない(人ごとの表で見る)
    assert_no_match "固定東へ", response.body
  end

  test "①の班の時間割の表は、札も並べ替えもしない" do
    west = stay_group("回る西", %w[正面ゲート 駐車場], style: :rotate)
    keepers = west.to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    staff("あ待機")
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] })

    get rotation_group_url(RotationGroup.find_by!(name: "回る西"))
    assert_select ".staff-relief-tag", 0
    assert_select ".place-tag-reliever", 0
  end

  test "②の班には「ローテーション順」のボタンを出さない(①には出す)" do
    stay_group("固定西", %w[正面ゲート 駐車場])
    stay_group("回る東", %w[東門 搬入口], style: :rotate)
    stay = RotationGroup.find_by!(name: "固定西")
    rotate = RotationGroup.find_by!(name: "回る東")

    get rotation_groups_url
    assert_select "a[href^=?]", edit_sequence_rotation_group_path(stay), 0
    assert_select "a[href^=?]", edit_sequence_rotation_group_path(rotate)
    get overview_rotation_group_url(stay)
    assert_select "a", text: "ローテーション順", count: 0
    assert_no_match "班で回す／", response.body
    get overview_rotation_group_url(rotate)
    assert_select "a", text: "ローテーション順"
  end

  test "自動配置画面: 回り方の札は出さず、どのローテーションも「ローテーションで回す」の札" do
    gate, lot = stay_group("固定西", %w[正面ゲート 駐車場])
    door, dock = stay_group("回る東", %w[東門 搬入口], style: :rotate)
    people = [ gate, lot, door, dock ].to_h { |post| [ post.id.to_s, [ staff("持ち場#{post.name}").id ] ] }
    WorkDay.create!(site: sites(:one), date: @date, assignments: people)

    get rotation_url
    assert_select "section.cluster-card[aria-label=?]", "ローテーション「固定西」" do
      assert_select ".pill-group", text: "ローテーションで回す"
      assert_select ".pill-stay", 0
      assert_select ".cluster-status", text: /休憩回しが順に入る/
    end
    assert_select "section.cluster-card[aria-label=?]", "ローテーション「回る東」" do
      assert_select ".pill-group", text: "ローテーションで回す"
      assert_select ".pill-stay", 0
    end
  end
end
