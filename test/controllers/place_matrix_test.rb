require "test_helper"

# 場所ごとの時間割(全部の班の［場所ごと］と、班ごとの時間割)。壁に貼る配置表の形:
#   横 = 配置場所(登録した順) → 右端に「休憩」「待機」、縦 = 時刻、マス = その時間にそこへ入る人の名札
# 入れ替え: マスの名札どうし(押す・ドラッグ)、休憩・待機の名札とも。「この班の人」の名前どうしで2人の1日を丸ごと
class PlaceMatrixTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    ScheduleSlot.delete_all # fixture のコマは除いて見る
  end

  def post_named(name, required: 1)
    Post.create!(name:, rotation_type: "single_post", required_count: required).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def group_named(name, posts, from: "08:00", to: "10:00", minutes: 60)
    RotationGroup.create!(name:, rotation_type: posts.size > 1 ? "multi_post" : "single_post", start_time: Time.zone.parse(from),
                          end_time: Time.zone.parse(to), slot_duration_minutes: minutes).tap { |g| g.posts << posts }
  end

  def slot(group, staff, from, to, post: nil, type: :duty, next_day: false)
    group.schedule_slots.create!(staff:, post:, slot_type: type, work_date: @date, next_day:,
                                 start_time: Time.zone.parse(from), end_time: Time.zone.parse(to))
  end

  def row_at(time)
    css_select(".place-matrix-table tbody tr").find { |tr| tr.at_css(".time-start").text.strip == time }
  end

  def column_keys = css_select("th.place-col-head").map { |th| th["data-column-key"] }

  def names_in(time, key)
    index = column_keys.index(key)
    row_at(time).css("td")[index].css("li.place-tag .slot-name").map { |el| el.text.strip }
  end

  # 正面ゲート(先に登録)・受付の2カ所を3人で回す。08:00 と 09:00 の2コマ
  def three_people_two_posts
    @gate = post_named("正面ゲート")
    @desk = post_named("受付")
    @group = group_named("正面", [ @desk, @gate ]) # 班に入れた順ではなく、配置場所を登録した順に並ぶ
    @ito, @suzuki, @takahashi = %w[伊藤 鈴木 高橋].map { |n| Staff.create!(name: n) }
    @s = {
      gate8: slot(@group, @ito, "08:00", "09:00", post: @gate), desk8: slot(@group, @suzuki, "08:00", "09:00", post: @desk),
      rest8: slot(@group, @takahashi, "08:00", "09:00", type: :rest),
      gate9: slot(@group, @takahashi, "09:00", "10:00", post: @gate), desk9: slot(@group, @ito, "09:00", "10:00", post: @desk),
      wait9: slot(@group, @suzuki, "09:00", "10:00", type: :standby)
    }
  end

  test "横は配置場所(登録した順)と休憩・待機、縦は時刻、マスはそこへ入る人の名前" do
    three_people_two_posts
    get rotation_group_url(@group)
    assert_response :success

    assert_equal %w[正面ゲート 受付 休憩 待機], css_select("th.place-col-head .place-col-name").map { |el| el.text.strip }
    assert_equal [ @gate.id.to_s, @desk.id.to_s, "standby:rest", "standby:standby" ], column_keys
    assert_equal %w[08:00 09:00], css_select(".place-matrix-table tbody .time-start").map { |el| el.text.strip }
    assert_equal %w[伊藤], names_in("08:00", @gate.id.to_s)
    assert_equal %w[鈴木], names_in("08:00", @desk.id.to_s)
    assert_equal %w[高橋], names_in("08:00", "standby:rest")
    assert_equal [], names_in("08:00", "standby:standby")
    assert_equal %w[高橋], names_in("09:00", @gate.id.to_s)
    assert_equal %w[鈴木], names_in("09:00", "standby:standby")
    # 時刻の列は左に固定(見出しの行も)。休憩・待機の列は持ち場の列と見分ける
    assert_select "th.sticky-col.time-row-label", count: 2
    assert_select "th.place-col-head.place-col-off.place-off-start", count: 1, text: /休憩/
    # 人ごとの表の部品・ほかの班の表示は出さない
    assert_select ".staff-header, .staff-slot-elsewhere", 0
  end

  test "名札は人ごとの色で、「この班の人」の色と同じ。休憩の合計は「この班の人」に出る" do
    three_people_two_posts
    get rotation_group_url(@group)

    assert_equal %w[伊藤 鈴木 高橋], css_select(".matrix-person .matrix-person-name").map { |el| el.text.strip }
    chip_style = css_select(".matrix-person[data-staff-id='#{@ito.id}']").first["style"]
    css_select("li.place-tag[data-staff-id='#{@ito.id}']").each { |tag| assert_equal chip_style, tag["style"] }
    assert_not_equal chip_style, css_select(".matrix-person[data-staff-id='#{@suzuki.id}']").first["style"]
    # 高橋さんは 08:00 の1コマ(60分)休憩。鈴木さんは 09:00 の待機(60分)
    assert_select ".matrix-person[data-staff-id='#{@takahashi.id}'] .staff-rest-minutes", text: "休憩 60分"
    assert_select ".matrix-person[data-staff-id='#{@suzuki.id}'] .staff-rest-minutes", text: "休憩 60分"
    assert_select ".matrix-person[data-staff-id='#{@ito.id}'] .staff-rest-minutes", text: "休憩 0分"
  end

  test "入れ替えの道具: 名札は押す・ドラッグで入れ替え、休憩・待機の列は指を離した名札と入れ替える。「この班の人」の名前は2人の1日を丸ごと" do
    three_people_two_posts
    get board_rotation_groups_url(view: "place")

    assert_select "li.place-tag[data-slot-id='#{@s[:gate8].id}'][data-action='click->tap-swap#pickSlot']"
    assert_select "ul.place-slot-list[data-controller=drag][data-drag-mode-value=schedule_slot][data-drag-group=rotation-matrix][data-drag-id='#{@gate.id}']", count: 2
    assert_select "ul.place-slot-list[data-drag-id='#{@gate.id}'][data-drag-swap]", 0
    assert_select "ul.place-slot-list[data-drag-id='standby:rest'][data-drag-swap=hover]", count: 2
    assert_select "ul.place-slot-list[data-drag-id='standby:standby'][data-drag-swap=hover]", count: 2
    assert_select "ul.matrix-people-list[data-controller=drag][data-drag-mode-value=swap_staff][data-rotation-group-id='#{@group.id}']" do
      assert_select "li.matrix-person[data-staff-id='#{@ito.id}'][data-staff-name='伊藤'][data-action='click->tap-swap#pickStaff']"
    end
    # ドラッグの相手は、指(マウス)の下の名札を drag_controller.js の pointerSwapSelector で探す
    assert_select "ul[data-drag-mode-value='schedule_slot'] > li[data-slot-id]", count: 6
    assert_select "ul[data-drag-mode-value='swap_staff'] > li.matrix-person", count: 3
    # 直す道具は［直す］のときだけ
    assert_select ".matrix-people-note.edit-only", text: /2人の名前を順に押すと/
    assert_select "li.place-tag .override-editor.edit-only", count: 6
  end

  test "マスの名札どうし・休憩の名札との入れ替えが保存され、表に出る" do
    three_people_two_posts
    patch swap_schedule_slot_path(@s[:gate8]), params: { target_slot_id: @s[:desk8].id }, as: :json
    assert_response :success
    patch swap_schedule_slot_path(@s[:gate8]), params: { target_slot_id: @s[:rest8].id }, as: :json
    assert_response :success

    get rotation_group_url(@group)
    assert_equal %w[高橋], names_in("08:00", @gate.id.to_s)
    assert_equal %w[伊藤], names_in("08:00", @desk.id.to_s)
    assert_equal %w[鈴木], names_in("08:00", "standby:rest")
  end

  test "待機の名札と入れ替えられる" do
    three_people_two_posts
    patch swap_schedule_slot_path(@s[:gate9]), params: { target_slot_id: @s[:wait9].id }, as: :json
    assert_response :success

    get rotation_group_url(@group)
    assert_equal %w[鈴木], names_in("09:00", @gate.id.to_s)
    assert_equal %w[高橋], names_in("09:00", "standby:standby")
  end

  test "「この班の人」の2人を選ぶと、2人の1日の担当が丸ごと入れ替わる(もう一度で元に戻る)" do
    three_people_two_posts
    patch swap_staff_schedules_rotation_group_path(@group), params: { staff_a_id: @ito.id, staff_b_id: @suzuki.id }, as: :json
    assert_response :success

    get rotation_group_url(@group)
    assert_equal %w[鈴木], names_in("08:00", @gate.id.to_s)
    assert_equal %w[伊藤], names_in("08:00", @desk.id.to_s)
    assert_equal %w[鈴木], names_in("09:00", @desk.id.to_s)
    assert_equal %w[伊藤], names_in("09:00", "standby:standby")

    patch swap_staff_schedules_rotation_group_path(@group), params: { staff_a_id: @ito.id, staff_b_id: @suzuki.id }, as: :json
    get rotation_group_url(@group)
    assert_equal %w[伊藤], names_in("08:00", @gate.id.to_s)
  end

  test "どの班にも入っていない出勤の人は、［直す］で時間割のマスへドラッグして班に入れられる" do
    gate = post_named("正面ゲート")
    group = group_named("正面", [ gate ], minutes: 30)
    first = Staff.create!(name: "最初の人")
    group.set_staffs_on!(@date, [ first.id ])
    RotationScheduleGenerator.new(group, date: @date).call
    loose = Staff.create!(name: "未配属の人").tap { |s| s.work_histories.create!(work_date: @date) }

    get board_rotation_groups_url(view: "place")
    assert_select "ul[data-drag-mode-value=assign_staff][data-drag-group=unassigned-staff-pool] li[data-staff-id='#{loose.id}']"
    assert_select "ul.place-slot-list[data-drag-group=rotation-matrix][data-rotation-group-id='#{group.id}']", minimum: 1

    post add_staff_rotation_group_path(group), params: { staff_id: loose.id }, as: :json
    assert_response :success
    get rotation_group_url(group)
    assert_select ".matrix-person-name", text: "未配属の人"
    assert_select "li.place-tag .slot-name", text: "未配属の人", minimum: 1
  end

  test "2人以上の配置場所は、1つのマスに名札を並べ、見出しに人数。足りない時間は「空き」と出す" do
    gate = post_named("正面ゲート", required: 2)
    group = group_named("正面", [ gate ])
    a, b, c = %w[阿部 馬場 千葉].map { |n| Staff.create!(name: n) }
    slot(group, a, "08:00", "09:00", post: gate)
    slot(group, b, "08:00", "09:00", post: gate)
    slot(group, c, "08:00", "09:00", type: :rest)
    slot(group, c, "09:00", "10:00", post: gate)

    get rotation_group_url(group)
    assert_select "th.place-col-head .place-col-count", text: "2人"
    assert_equal %w[阿部 馬場], names_in("08:00", gate.id.to_s)
    assert_equal %w[千葉], names_in("09:00", gate.id.to_s)
    # 2人以上の欄は、指を離したところの名札と入れ替える
    assert_select "ul.place-slot-list[data-drag-id='#{gate.id}'][data-drag-swap=hover]", count: 2
    index = column_keys.index(gate.id.to_s)
    assert_nil row_at("08:00").css("td")[index].at_css(".place-gap")
    assert_equal "空き", row_at("09:00").css("td")[index].at_css(".place-gap").text.strip
  end

  test "例外配置で休憩にした人は「休憩」の列に「例外」の印つきで出て、✎から元に戻せる" do
    three_people_two_posts
    @group.schedule_overrides.create!(staff: @ito, work_date: @date, start_time: Time.zone.parse("08:00"), slot_type: :rest)
    @s[:gate8].update!(slot_type: :rest, post: nil)

    get rotation_group_url(@group)
    assert_equal %w[伊藤 高橋], names_in("08:00", "standby:rest").sort_by { |n| n == "伊藤" ? 0 : 1 }
    assert_select "li.place-tag-override[data-staff-id='#{@ito.id}'] .place-override-mark", text: "例外"
    assert_select "li.place-tag-override[data-staff-id='#{@ito.id}'] select[name=post_id] option[selected][value=rest]"
    assert_select "li.place-tag-override[data-staff-id='#{@ito.id}'] select[name=post_id] option[value='']", text: "（通常のローテーション順に戻す）"
    index = column_keys.index(@gate.id.to_s)
    assert_equal "空き", row_at("08:00").css("td")[index].at_css(".place-gap").text.strip
  end

  test "「初」はその人がその配置場所に入る最初のコマにだけ付く" do
    gate = post_named("正面ゲート")
    group = group_named("正面", [ gate ])
    new_face = Staff.create!(name: "新人")
    slot(group, new_face, "08:00", "09:00", post: gate)
    slot(group, new_face, "09:00", "10:00", post: gate)

    get rotation_group_url(group)
    assert_select "li.place-tag .exp-badge-first", count: 1
    assert_select row_at("08:00"), ".exp-badge-first", text: "初"
  end

  test "夜勤: 縦の時刻は翌日まで「翌02:00」の形で続き、翌日のコマも同じ列に出る" do
    gate = post_named("夜間口")
    group = group_named("夜勤口", [ gate ], from: "22:00", to: "02:00", minutes: 120)
    a, b = %w[夜一 夜二].map { |n| Staff.create!(name: n) }
    slot(group, a, "22:00", "00:00", post: gate)
    slot(group, b, "22:00", "00:00", type: :rest)
    slot(group, b, "00:00", "02:00", post: gate, next_day: true)
    slot(group, a, "00:00", "02:00", type: :rest, next_day: true)

    get rotation_group_url(group)
    assert_equal %w[22:00 翌00:00], css_select(".place-matrix-table tbody .time-start").map { |el| el.text.strip }
    assert_equal %w[夜二], names_in("翌00:00", gate.id.to_s)
    assert_equal %w[夜一], names_in("翌00:00", "standby:rest")
    assert_select "tr[data-now-row][data-now-from='#{24 * 60}'][data-now-to='#{26 * 60}']"
  end

  test "全部の班の［場所ごと］でも同じ形で、班ごとに表が並ぶ" do
    three_people_two_posts
    other_post = post_named("救護室")
    other = group_named("救護", [ other_post ])
    slot(other, Staff.create!(name: "佐藤"), "08:00", "10:00", post: other_post)

    get board_rotation_groups_url(view: "place")
    assert_select "#rotation-board-#{@group.id} th.place-col-head", count: 4
    assert_select "#rotation-board-#{other.id} th.place-col-head", count: 1, text: /救護室/
    assert_select "#rotation-board-#{other.id} .matrix-person-name", text: "佐藤"
  end

  test "例外配置で1コマだけ入ったほかの班の配置場所は列に出るが、ほかの時間に「空き」は出さない" do
    three_people_two_posts
    elsewhere = post_named("搬入口") # ほかの班の配置場所
    group_named("搬入", [ elsewhere ])
    @group.schedule_overrides.create!(staff: @ito, work_date: @date, start_time: Time.zone.parse("08:00"), post: elsewhere, slot_type: :duty)
    @s[:gate8].update!(post: elsewhere)

    get rotation_group_url(@group)
    assert_equal [ @gate.id.to_s, @desk.id.to_s, elsewhere.id.to_s, "standby:rest", "standby:standby" ], column_keys
    assert_equal %w[伊藤], names_in("08:00", elsewhere.id.to_s)
    index = column_keys.index(elsewhere.id.to_s)
    assert_nil row_at("09:00").css("td")[index].at_css(".place-gap"), "例外で足された列には「空き」を出さない"
    # この班の配置場所が空いた時間には出す
    gate_index = column_keys.index(@gate.id.to_s)
    assert_select row_at("08:00").css("td")[gate_index], ".place-gap", text: "空き"
  end

  test "班で回す配置場所をその日だけ単独交代で使うと、元の班の表には列を出さない(「空き」にもしない)" do
    gate, lot = %w[東門 西門].map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "門", required_count: 1)
          .tap { |p| p.post_activations.create!(active_date: @date) }
    end
    group = RotationGroup.create!(name: "門", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    group.posts << [ gate, lot ]
    PostActivation.set!(lot, @date, solo: true)
    a = Staff.create!(name: "東の人")
    slot(group, a, "08:00", "09:00", post: gate)
    slot(group, a, "09:00", "10:00", post: gate)

    get rotation_group_url(group)
    assert_equal [ gate.id.to_s ], column_keys
    assert_select ".place-gap", 0
  end

  test "スマホ幅のために、8コマごとに配置場所の名前の行をはさむ(時刻の行には数えない)" do
    gate = post_named("正面ゲート")
    desk = post_named("受付")
    group = group_named("正面", [ gate, desk ], from: "08:00", to: "18:00", minutes: 60)
    staff = Staff.create!(name: "通しの人")
    10.times { |i| slot(group, staff, format("%02d:00", 8 + i), format("%02d:00", 9 + i), post: gate) }

    get rotation_group_url(group)
    assert_select "tr.place-repeat-head[aria-hidden=true]", count: 1 do
      assert_select "td.place-repeat-name", text: "正面ゲート"
    end
    assert_select "tr[data-now-row]", count: 10
  end
end
