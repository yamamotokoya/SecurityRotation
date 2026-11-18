require "test_helper"

# 班をまたいで休憩回しを共有する日の時間割。全部の班を回る休憩回し(全体の休憩回し)はどの班にも属さないので、
# 班の表の「この班の人」には出さず、班の表の前の「全体の休憩回し」と、人ごとの表の右端のまとまりに出す。
# 班の表のマスには印「回」を付ける。班の中の休憩回し(「配置場所は固定」の班)は今のまま班に出す
class SharedRelieversOnBoardTest < ActionDispatch::IntegrationTest
  setup do
    @date = Date.current
  end

  def active_post(name, code)
    Post.create!(name:, required_count: 1, rotation_type: "multi_post", rotation_group_code: code).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def make_day!(shared:, style: :rotate, people: 7)
    RotationScheduleGenerator.call_grouped_by_code(date: @date) # fixture の分を片付けておく
    Site.update_all(shared_relief: shared)
    %w[正門 西口 北口].each { |name| RotationGroup.create!(name:, rotation_type: "multi_post", rotation_style: style) }
    posts = [ active_post("正門荷物検査", "正門"), active_post("西口1", "西口"), active_post("西口2", "西口"), active_post("北口1", "北口"), active_post("北口2", "北口") ]
    WorkHistory.where(work_date: @date).delete_all
    staffs = people.times.map { |i| Staff.create!(name: "共有#{i + 1}").tap { |s| s.work_histories.create!(work_date: @date) } }
    result = StaffAllocator.new(posts:, staffs:, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    RotationGroup.find_by!(name: "正門")
  end

  def relievers(group) = Staff.where(id: SharedReliefScheduler.saved(group.site_id, @date)["reliever_ids"]).to_a

  test "全体の休憩回しの人は「この班の人」に出さず、マスに印「回」を付け、班の表の前の「全体の休憩回し」に1日の流れを出す" do
    group = make_day!(shared: true)
    floaters = relievers(group)
    in_group = floaters.select { |staff| group.slots_on(@date).exists?(staff:) }
    assert in_group.any?, "前提: 全体の休憩回しの人がこの班の配置場所にも入る"

    sign_in_as users(:one)
    [ rotation_group_path(group), board_rotation_groups_path(view: "place") ].each do |path|
      get path
      assert_response :success
      in_group.each do |staff|
        assert_select "#rotation-board-#{group.id} .matrix-person[data-staff-name=?]", staff.name, count: 0
        assert_select "#rotation-board-#{group.id} .place-tag[data-staff-id=?] .place-relief-mark", staff.id.to_s, text: "回"
      end
      assert_select "#rotation-board-#{group.id} .matrix-relief-note", text: /回の付いた名札は、全体の休憩回しの人です/
      assert_select "#rotation-board-#{group.id} .staff-relief-tag", count: 0
      # 持ち場の人には印を付けない
      regulars = group.slots_on(@date).map(&:staff).uniq - floaters
      regulars.each { |staff| assert_select "#rotation-board-#{group.id} .place-tag[data-staff-id=?] .place-relief-mark", staff.id.to_s, count: 0 }
    end

    # 「全体の休憩回し」は場所ごとの表の班の表の前に1か所だけ。名前・休憩・どの時間にどの班のどの配置場所か
    get board_rotation_groups_path(view: "place")
    assert_select "#shared-relievers", count: 1
    assert_select "#shared-relievers + .board-page, #shared-relievers ~ .matrix-board", minimum: 1
    floaters.each do |staff|
      assert_select "#shared-relievers .shared-reliever[data-staff-id=?] .shared-reliever-name", staff.id.to_s, text: staff.name
      assert_select "#shared-relievers .shared-reliever[data-staff-id=?] .shared-reliever-rest", staff.id.to_s, text: /休憩 \d+分/
    end
    duty = ScheduleSlot.where(work_date: @date, staff: in_group.first, slot_type: :duty).includes(:post, :rotation_group).min_by(&:start_minute)
    assert_select "#shared-relievers .shared-reliever[data-staff-id=?] .shared-reliever-step", in_group.first.id.to_s,
                  text: /\A\s*#{duty.start_label}〜\d{2}:\d{2}\s*#{duty.post.name}（#{duty.rotation_group.name}）\s*\z/
    assert_select "#shared-relievers a[href=?]", board_rotation_groups_path(view: "person")
  end

  test "人ごとの表では、全体の休憩回しの人を班の列のまとまりに入れず、右端の「全体の休憩回し」に並べる" do
    group = make_day!(shared: true)
    floaters = relievers(group)

    sign_in_as users(:one)
    get board_rotation_groups_path(view: "person")
    assert_response :success
    assert_select ".person-group-row th.person-group", text: "全体の休憩回し", count: 1
    assert_equal "全体の休憩回し", css_select(".person-group-row th.person-group").last.text.strip
    staff_ids = css_select(".person-staff-row th.person-staff").map { |th| th["data-staff-id"].to_i }
    assert_equal floaters.map(&:id).sort, staff_ids.last(floaters.size).sort, "右端に並ぶ"
    assert_equal staff_ids.uniq, staff_ids, "1人1列"
  end

  test "共有リンクの全員の表でも、全体の休憩回しの人は班の表に出さず「全体の休憩回し」の表に出す" do
    group = make_day!(shared: true)
    floaters = relievers(group)
    sign_in_as users(:one)
    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out

    get shared_schedule_path(token)
    assert_response :success
    sections = css_select(".shared-group").to_a
    relief = sections.find { |section| section.at_css("h2").text == "全体の休憩回し" }
    assert relief
    floaters.each do |staff|
      (sections - [ relief ]).each { |section| assert_not_includes section.css("thead th").map(&:text), staff.name }
      assert_includes relief.css("thead th").map(&:text), staff.name
    end
    # 自分の1日の流れは今のまま
    get shared_schedule_path(token, staff_id: floaters.first.id)
    assert_select "h2", text: "#{floaters.first.name} さんの1日"
  end

  test "共有しない現場は何も変わらない(印・一言・全体の休憩回しが出ない)" do
    group = make_day!(shared: false)

    sign_in_as users(:one)
    get rotation_group_path(group)
    assert_response :success
    assert_select "#rotation-board-#{group.id} .matrix-relief-note", count: 0
    assert_select "#rotation-board-#{group.id} .place-relief-mark", count: 0
    assert_select "#rotation-board-#{group.id} .staff-relief-tag", count: 0
    assert_select "#rotation-board-#{group.id} .matrix-person", count: group.slots_on(@date).map(&:staff_id).uniq.size
    get board_rotation_groups_path(view: "place")
    assert_select "#shared-relievers", count: 0
    get board_rotation_groups_path(view: "person")
    assert_select ".person-group-row th.person-group", text: "全体の休憩回し", count: 0
  end

  test "班の中の休憩回し(「配置場所は固定」の班)は今のまま班に出す(札は付き、全体の休憩回しには出さない)" do
    group = make_day!(shared: false, style: :stay, people: 8)
    reliever_ids = SharedReliefScheduler.stay_record_for(group, @date)&.dig("reliever_ids").to_a
    assert reliever_ids.any?, "前提: 休憩回しの人がいる"

    sign_in_as users(:one)
    get rotation_group_path(group)
    assert_response :success
    assert_select "#rotation-board-#{group.id} .matrix-relief-note", count: 0
    assert_select "#rotation-board-#{group.id} .staff-relief-tag[title=?]", "持ち場の人が休むコマに、その配置場所へ入ります"
    assert_select "#rotation-board-#{group.id} .place-relief-mark", count: 0
    get board_rotation_groups_path(view: "place")
    assert_select "#shared-relievers", count: 0
  end
end
