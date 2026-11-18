require "test_helper"

# 班をまたいで休憩回しを共有する班の時間割(場所ごと・班ごと)で、休憩回しの人に札を付け、
# 「ほかの班の配置場所にも入る・休憩は人ごとの表で見られる」と一言知らせる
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

  test "共有する班の表では、休憩回しの人に札を付け、表の上に一言と人ごとの表へのリンクを出す" do
    group = make_day!(shared: true)
    relievers = Staff.where(id: SharedReliefScheduler.saved(group.site_id, @date)["reliever_ids"]).to_a
    in_group = relievers.select { |staff| group.slots_on(@date).exists?(staff:) }
    assert in_group.any?, "前提: 休憩回しの人がこの班の配置場所にも入る"

    sign_in_as users(:one)
    [ rotation_group_path(group), board_rotation_groups_path(view: "place") ].each do |path|
      get path
      assert_response :success
      assert_select "#rotation-board-#{group.id} .matrix-relief-note", text: /休憩回しの人（.+さん）は、ほかの班の配置場所にも入ります。休憩は人ごとの表で見られます。/
      assert_select "#rotation-board-#{group.id} .matrix-relief-note a[href=?]", board_rotation_groups_path(view: "person"), text: "人ごとの表"
      in_group.each do |staff|
        assert_select "#rotation-board-#{group.id} .matrix-person[data-staff-name=?] .staff-relief-tag", staff.name, text: "休憩回し"
      end
    end
    # 休憩がほかの班の表に書かれている人には、その班の表で、休憩の分数の横に見える文字で添える
    pairs = RotationGroup.where(name: %w[正門 西口 北口]).flat_map do |board_group|
      relievers.select do |staff|
        board_group.slots_on(@date).exists?(staff:) &&
          ScheduleSlot.where(work_date: @date, staff:).where.not(rotation_group: board_group).where.not(slot_type: :duty).exists?
      end.map { |staff| [ board_group, staff ] }
    end
    assert pairs.any?, "前提: 休憩がほかの班に書かれている休憩回しの人がいる"
    board_group, staff = pairs.first
    get rotation_group_path(board_group)
    assert_select "#rotation-board-#{board_group.id} .matrix-person[data-staff-name=?] .staff-rest-other", staff.name, text: "（ほかの班を含む）"
    # 休憩がその班の表にだけある持ち場の人には添えない
    home = group.slots_on(@date).where(slot_type: :rest).map(&:staff).find { |person| ScheduleSlot.where(work_date: @date, staff: person).where.not(rotation_group: group).none? }
    if home
      get rotation_group_path(group)
      assert_select "#rotation-board-#{group.id} .matrix-person[data-staff-name=?] .staff-rest-other", home.name, count: 0
    end
  end

  test "休憩回しの人が多いときは、名前を3人まで出して「ほか◯人」" do
    view = ActionView::Base.empty.extend(RotationGroupsHelper)
    staffs = 5.times.map { |i| Staff.new(name: "人#{i}") }
    assert_equal "人0さん・人1さん・人2さん ほか2人", view.reliever_names_text(staffs)
    assert_equal "人0さん・人1さん", view.reliever_names_text(staffs.first(2))
  end

  test "共有しない班の表には、札も一言も出さない" do
    group = make_day!(shared: false)

    sign_in_as users(:one)
    get rotation_group_path(group)
    assert_response :success
    assert_select "#rotation-board-#{group.id} .matrix-relief-note", count: 0
    assert_select "#rotation-board-#{group.id} .staff-relief-tag", count: 0
    assert_select "#rotation-board-#{group.id} .staff-rest-other", count: 0
  end

  test "「配置場所は固定」の班は今のまま(休憩回しの札は付き、共有の一言は出さない)" do
    group = make_day!(shared: false, style: :stay, people: 8)
    reliever_ids = SharedReliefScheduler.stay_record_for(group, @date)&.dig("reliever_ids").to_a
    assert reliever_ids.any?, "前提: 休憩回しの人がいる"

    sign_in_as users(:one)
    get rotation_group_path(group)
    assert_response :success
    assert_select "#rotation-board-#{group.id} .matrix-relief-note", count: 0
    assert_select "#rotation-board-#{group.id} .staff-relief-tag[title=?]", "持ち場の人が休むコマに、その配置場所へ入ります"
  end
end
