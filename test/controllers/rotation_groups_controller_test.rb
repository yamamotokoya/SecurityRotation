require "test_helper"

class RotationGroupsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @post = Post.create!(name: "検証用ポスト", required_count: 1, rotation_type: "single_post")
    @post.post_activations.create!(active_date: Date.current)
    @staff1 = Staff.create!(name: "検証太郎", employee_number: "verify-1")
    @staff2 = Staff.create!(name: "検証花子", employee_number: "verify-2")

    @group = RotationGroup.create!(
      name: "検証グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    @group.post_ids = [ @post.id ]
    @group.staff_ids = [ @staff1.id, @staff2.id ]

    RotationScheduleGenerator.new(@group).call
  end

  test "changing a slot's duration and then reverting it keeps later slots aligned with staff assigned" do
    # 08:00のコマを40分交代に変更
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 40 }
    assert_redirected_to @group

    # 基本の交代時間(30分)に戻す
    patch update_time_slot_rotation_group_url(@group), params: { start_time: "08:00", slot_duration_minutes: 30 }
    assert_redirected_to @group

    # 例外ルールがDB上もきちんと消えていること
    assert_equal 0, @group.rotation_group_time_rules.count

    # 30分刻みのコマ境界どおりにスロットが作り直されており、
    # どのスロットにもスタッフが割り当たっていること(名前が消えていないこと)
    slots = @group.schedule_slots.order(:start_time)
    expected_starts = [ "08:00", "08:30", "09:00", "09:30" ]

    assert_equal expected_starts, slots.map { |s| s.start_time.strftime("%H:%M") }.uniq
    assert slots.all? { |s| s.staff_id.present? }, "全てのスロットにスタッフが割り当たっていること"
  end

  test "index shows the post count (not each post individually), linking to the group's detail page" do
    @group.update!(rotation_type: "multi_post")
    @post.update!(rotation_type: "multi_post", rotation_group_code: @group.name)

    get rotation_groups_url
    assert_response :success

    assert_select "a[href=?]", overview_rotation_group_path(@group), text: /1カ所/
    assert_select "a[href=?]", edit_post_path(@post, return_to: rotation_groups_path), count: 0
  end

  test "index only lists circulation (multi_post) groups, not the dedicated single_post/fixed ones" do
    assert_equal "single_post", @group.rotation_type, "前提: セットアップのグループは単独交代のまま"

    get rotation_groups_url
    assert_response :success

    assert_select "td strong", text: @group.name, count: 0
  end

  test "board shows every rotation group's matrix on one page" do
    other_post = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "single_post")
    other_post.post_activations.create!(active_date: Date.current)
    other_group = RotationGroup.create!(
      name: "検証グループ2",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("10:00"),
      slot_duration_minutes: 30
    )
    other_group.post_ids = [ other_post.id ]
    other_group.staff_ids = [ @staff1.id ]
    RotationScheduleGenerator.new(other_group).call

    get board_rotation_groups_url
    assert_response :success

    assert_select "##{dom_id_for_board(@group)}"
    assert_select "##{dom_id_for_board(other_group)}"
  end

  test "board shows today's date in the heading" do
    get board_rotation_groups_url
    assert_response :success

    expected_label = ApplicationController.helpers.japanese_date_label(Date.current)
    assert_select "h1", text: /#{Regexp.escape(expected_label)}の時間割/
  end

  test "generate_by_code redirects to the combined board page" do
    # call_grouped_by_code は本日出勤しているスタッフのみを対象にするため、出勤登録しておく
    # (@postの本日必要フラグはsetupで既に有効化済み)
    @staff1.work_histories.create!(work_date: Date.current)
    @staff2.work_histories.create!(work_date: Date.current)

    post generate_by_code_rotation_groups_url

    assert_redirected_to board_rotation_groups_path
  end

  test "update_time_slot honors return_to so editing from the board page returns there" do
    patch update_time_slot_rotation_group_url(@group),
      params: { start_time: "08:00", slot_duration_minutes: 40, return_to: board_rotation_groups_path }

    assert_redirected_to board_rotation_groups_path
  end

  test "ng pairs are serialized in the { a:, b: } shape the drag JS expects" do
    staff_a = Staff.create!(name: "NG太郎", employee_number: "ng-1")
    staff_b = Staff.create!(name: "NG花子", employee_number: "ng-2")
    NgPair.create!(staff: staff_a, ng_staff: staff_b, reason: "テスト")

    get rotation_group_url(@group)
    assert_response :success

    board = css_select("##{dom_id_for_board(@group)}").first
    ng_pairs = JSON.parse(board["data-ng-pairs"])

    assert_includes ng_pairs, { "a" => staff_a.id, "b" => staff_b.id, "reason" => "テスト" }
  end

  test "adding a post via group edit keeps it merged after the next bulk generation" do
    main_post = Post.create!(name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_JOIN")
    group = RotationGroup.create!(
      name: "GROUP_JOIN",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ main_post.id ]

    solo_post = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "single_post")
    [ main_post, solo_post ].each { |p| p.post_activations.create!(active_date: Date.current) }

    patch rotation_group_url(group), params: {
      rotation_group: {
        name: group.name, start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30,
        rotation_type: "multi_post", post_ids: [ main_post.id, solo_post.id ]
      }
    }
    assert_redirected_to group

    # グループ編集で追加したら、ポスト自身のrotation_type/rotation_group_codeも
    # このグループに合わせて更新されていること
    solo_post.reload
    assert_equal "multi_post", solo_post.rotation_type
    assert_equal "GROUP_JOIN", solo_post.rotation_group_code

    # 一括生成をかけ直しても、別グループに切り出されず同じグループのままであること
    @staff1.work_histories.find_or_create_by!(work_date: Date.current)
    RotationScheduleGenerator.call_grouped_by_code(assignments: nil)

    group.reload
    assert_includes group.posts, solo_post
    assert_not RotationGroup.where(name: "東園巡回").exists?, "別グループが新規作成されていないこと"
  end

  test "removing a post via group edit resets it back to single_post rotation" do
    post_a = Post.create!(name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_LEAVE")
    post_b = Post.create!(name: "東園巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "GROUP_LEAVE")
    group = RotationGroup.create!(
      name: "GROUP_LEAVE",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    group.post_ids = [ post_a.id, post_b.id ]

    patch rotation_group_url(group), params: {
      rotation_group: {
        name: group.name, start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30,
        rotation_type: "multi_post", post_ids: [ post_a.id ]
      }
    }
    assert_redirected_to group

    post_b.reload
    assert_equal "single_post", post_b.rotation_type
    assert_nil post_b.rotation_group_code
  end

  test "index links to the settings screen (staff/time), not the old post-checkbox edit form" do
    @group.update!(rotation_type: "multi_post")

    get rotation_groups_url
    assert_response :success

    assert_select "a[href=?]", edit_settings_rotation_group_path(@group, return_to: rotation_groups_path), text: "設定"
  end

  test "settings screen only manages time settings, not staff assignment" do
    # スタッフの割り振りは自動配置画面の一括生成が担うため、
    # この画面にはスタッフ選択のチェックボックスを置かない
    get edit_settings_rotation_group_url(@group)
    assert_response :success
    assert_select "input[name=?]", "rotation_group[staff_ids][]", count: 0

    other_staff = Staff.create!(name: "検証次郎", employee_number: "verify-3")

    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: {
        start_time: "08:00", end_time: "10:00", slot_duration_minutes: 30,
        staff_ids: [ other_staff.id ]
      }
    }

    # staff_idsを送っても無視され、元のスタッフのままであること
    @group.reload
    assert_equal [ @staff1.id, @staff2.id ].sort, @group.staff_ids.sort
  end

  test "saving an overnight shift (end before start) warns that no schedule will be made" do
    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: { start_time: "22:00", end_time: "06:00", slot_duration_minutes: 60 }
    }

    assert_redirected_to rotation_group_url(@group)
    assert_match(/日をまたぐ勤務時間にはまだ対応していない/, flash[:alert])
  end

  test "saving a normal day shift shows no overnight warning" do
    patch update_settings_rotation_group_url(@group), params: {
      rotation_group: { start_time: "08:00", end_time: "12:00", slot_duration_minutes: 60 }
    }

    assert_redirected_to rotation_group_url(@group)
    assert_nil flash[:alert]
  end

  test "deleting a group disbands its posts so they don't silently reform the same group" do
    other_post = Post.create!(name: "正門出口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園エリア")
    group = RotationGroup.create!(
      name: "東園エリア",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30,
      rotation_type: "multi_post"
    )
    @post.update!(rotation_type: "multi_post", rotation_group_code: group.name)
    group.post_ids = [ @post.id, other_post.id ]
    group.staff_ids = [ @staff1.id, @staff2.id ]
    RotationScheduleGenerator.new(group).call
    group_id = group.id

    delete rotation_group_url(group)
    assert_redirected_to rotation_groups_url

    assert_not RotationGroup.exists?(group_id)

    # 削除されたグループの担当ポストは単独交代に戻り、
    # 同じ名前のグループへ勝手に再編成されたりしないこと
    @post.reload
    other_post.reload
    assert_equal "single_post", @post.rotation_type
    assert_nil @post.rotation_group_code
    assert_equal "single_post", other_post.rotation_type
    assert_nil other_post.rotation_group_code

    # 自動配置画面でも「循環グループ」としては表示されないこと
    @staff1.work_histories.find_or_create_by!(work_date: Date.current)
    post rotation_path, params: { policy: "target_just" }
    get rotation_path
    assert_response :success
    assert_select "span", text: "🔄 東園エリア", count: 0
  end

  test "add_staff adds an unassigned staff to the group and regenerates its schedule" do
    orphan = Staff.create!(name: "検証孤立太郎", employee_number: "add-staff-1")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    post add_staff_rotation_group_url(@group), params: { staff_id: orphan.id }
    assert_response :success

    @group.reload
    assert_includes @group.staff_ids, orphan.id
    assert @group.schedule_slots.where(staff_id: orphan.id).exists?, "追加したスタッフの時間割が作られていること"
  end

  test "add_staff returns an error for an unknown staff" do
    post add_staff_rotation_group_url(@group), params: { staff_id: 0 }
    assert_response :not_found
  end

  test "board and show list attending staff who belong to no group" do
    orphan = Staff.create!(name: "検証孤立花子", employee_number: "add-staff-2")
    orphan.work_histories.find_or_create_by!(work_date: Date.current)

    get board_rotation_groups_url
    assert_response :success
    assert_select "li[data-staff-id=?]", orphan.id.to_s, text: /検証孤立花子/

    get rotation_group_url(@group)
    assert_response :success
    assert_select "li[data-staff-id=?]", orphan.id.to_s, text: /検証孤立花子/
  end

  test "board and show do not list a staff who already belongs to a group" do
    get board_rotation_groups_url
    assert_response :success
    assert_select "ul[data-drag-group=?] li[data-staff-id=?]", "unassigned-staff-pool", @staff1.id.to_s, count: 0
  end

  test "edit_sequence shows the current post order" do
    post_b = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "multi_post")
    @group.post_ids = [ @post.id, post_b.id ]

    get edit_sequence_rotation_group_url(@group)
    assert_response :success

    assert_select "input[name=?][value=?]", "sequence_items[]", "post_#{@post.id}"
    assert_select "input[name=?][value=?]", "sequence_items[]", "post_#{post_b.id}"
  end

  test "update_sequence saves a custom order including a rest marker and regenerates the schedule" do
    post_b = Post.create!(name: "検証用ポスト2", required_count: 1, rotation_type: "multi_post")
    @group.post_ids = [ @post.id, post_b.id ]

    patch update_sequence_rotation_group_url(@group), params: {
      sequence_items: [ "post_#{post_b.id}", "rest", "post_#{@post.id}" ]
    }
    assert_redirected_to @group

    @group.reload
    assert_equal [
      { "type" => "post", "post_id" => post_b.id },
      { "type" => "rest" },
      { "type" => "post", "post_id" => @post.id }
    ], @group.sequence_items

    # 時間割もこの並び順で作り直されていること
    slots_at_first_time = @group.schedule_slots.order(:start_time, :id).group_by(&:start_time).values.first
    assert slots_at_first_time.present?, "時間割が作り直されていること"
  end

  test "update_sequence honors return_to" do
    patch update_sequence_rotation_group_url(@group),
      params: { sequence_items: [ "post_#{@post.id}" ], return_to: board_rotation_groups_path }

    assert_redirected_to board_rotation_groups_path
  end

  private

  def dom_id_for_board(group)
    "rotation-board-#{group.id}"
  end

  test "循環グループを削除すると、配置場所の候補パターンからも消え、配置場所一覧に残らない" do
    member = Post.create!(name: "削除検証の門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "削除する巡回")
    candidate_only = Post.create!(name: "削除検証の裏口", required_count: 1, rotation_type: "single_post")
    candidate_only.post_rotation_options.create!(rotation_type: "multi_post", group_code: "削除する巡回")
    group = RotationGroup.for_post!(member)

    delete rotation_group_path(group)

    assert_not RotationGroup.exists?(group.id)
    assert_equal "single_post", member.reload.rotation_type
    assert_not PostRotationOption.exists?(group_code: "削除する巡回")

    get posts_path
    assert_response :success
    assert_no_match "削除する巡回", response.body
  end

  test "時間割ボードは編集中の日付のコマだけを表示し、過去の日付の時間割も見られる" do
    yesterday = Date.current.yesterday
    @group.slots_on(Date.current).destroy_all
    @group.schedule_slots.create!(staff: @staff1, post: @group.posts.first, start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("08:30"), slot_type: :duty, work_date: yesterday)

    patch work_date_path, params: { date: yesterday.iso8601 }
    get board_rotation_groups_path
    assert_response :success
    assert_select "h1.page-title", text: /#{yesterday.month}月#{yesterday.day}日/
    assert_match @staff1.name, response.body

    patch work_date_path, params: { shift: "today" }
    get rotation_group_path(@group)
    assert_response :success
    assert_no_match(/#{Regexp.escape(@staff1.name)}/, response.body)
  end

  test "別のグループと入れ替えた時間以外の空欄には、別のグループで入っている配置場所を出す" do
    other_post = Post.create!(name: "駐車場検証", required_count: 1, rotation_type: "single_post")
    other = RotationGroup.create!(name: "駐車場検証G", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    helper = Staff.create!(name: "応援三郎", employee_number: "verify-3")
    other_slot = other.schedule_slots.create!(staff: helper, post: other_post, slot_type: :duty, work_date: Date.current,
      start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("08:30"))
    other.schedule_slots.create!(staff: helper, post: other_post, slot_type: :duty, work_date: Date.current,
      start_time: Time.zone.parse("08:30"), end_time: Time.zone.parse("09:00"))
    mine = @group.slots_on(Date.current).find_by!(staff: @staff1, start_time: Time.zone.parse("08:00"))

    patch swap_schedule_slot_path(mine), params: { target_slot_id: other_slot.id }, as: :json
    assert_response :success

    get rotation_group_path(@group)
    assert_select ".staff-slot-elsewhere", text: /駐車場検証.*駐車場検証G/m
  end
end
