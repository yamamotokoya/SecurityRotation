require "test_helper"

# 時間割の画面の「どのローテーションにも入っていない出勤の人」の知らせと、ローテーションに入れるフォーム(add_staff)。
# 知らせは表の上の小さな枠で、［入れる］は出勤登録の画面の追加の流れ(staffs?add=1)へ移る(2026-11-26)。
# フォームの知らせもエラーも上の帯(flash)に出して、return_to(入れられなかったら back_to)へ戻す
class UnassignedPoolFormTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  setup do
    @post = Post.create!(name: "検証用ポスト", required_count: 1, rotation_type: "single_post")
    @post.post_activations.create!(active_date: Date.current)
    staff1 = Staff.create!(name: "検証太郎", employee_number: "pool-1")
    staff2 = Staff.create!(name: "検証花子", employee_number: "pool-2")
    @group = RotationGroup.create!(name: "検証グループ", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @post.id ]
    @group.staff_ids = [ staff1.id, staff2.id ]
    RotationScheduleGenerator.new(@group).call

    @orphan = Staff.create!(name: "検証未配属次郎", employee_number: "pool-3")
    @orphan.work_histories.find_or_create_by!(work_date: Date.current)
  end

  test "場所ごと・人ごとの表とも、表とメモより上に小さな知らせを出し、［入れる］で出勤登録の追加の流れへ移る" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    %w[place person].each do |view|
      get board_rotation_groups_url(view:)
      assert_response :success

      body = response.body
      pool = body.index("unassigned-pool-note")
      assert pool, "#{view}: 知らせが出る"
      assert pool < body.index("board-toolbar"), "表の上"
      assert pool < body.index("board-notes"), "メモより上"

      assert_select "#unassigned-pool", text: /1人が出勤していますが、どのローテーションにも入っていません/
      assert_select "#unassigned-pool", text: /検証未配属次郎さん/
      assert_select "#unassigned-pool a[href=?]", staffs_path(add: 1, return_to: board_rotation_groups_path(view:)), text: "入れる"
      # 名前ごとのフォームはもう無い(出勤登録の画面で選ぶ)。オレンジにもしない
      assert_select "#unassigned-pool form", 0
      assert_select "#unassigned-pool .btn-primary", 0
    end
  end

  test "入れるローテーションが無い日(交代なしの配置だけで余った人など)は、配置の画面で作り直すよう案内する" do
    ScheduleSlot.delete_all
    PostActivation.delete_all
    get board_rotation_groups_url
    assert_select "#unassigned-pool a[href=?]", rotation_path, text: "配置の画面"
  end

  test "［入れる］(ふつうのフォーム)で足すと、知らせを帯に出して同じ画面へ戻る" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    back = board_rotation_groups_path(view: "place")

    post add_staff_to_rotation_groups_path, params: { staff_id: @orphan.id, rotation_group_id: @group.id, arrival: "", return_to: back }
    assert_redirected_to back
    assert_response :see_other
    assert_includes @group.reload.staff_ids, @orphan.id
    assert @group.schedule_slots.where(staff_id: @orphan.id).exists?

    follow_redirect!
    assert_select ".flash-notice", text: /「検証未配属次郎」さんをローテーション「検証グループ」に入れ/
    assert_select "#unassigned-pool", count: 0
  end

  test "［入れる］で来る時刻を付けると、その時刻から入る" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    post add_staff_to_rotation_groups_path, params: { staff_id: @orphan.id, rotation_group_id: @group.id, arrival: "09:30",
                                                      return_to: board_rotation_groups_path(view: "place") }
    assert_response :see_other
    assert_equal [ "09:30" ], @group.schedule_slots.where(staff_id: @orphan.id).map(&:start_label)
  end

  test "［入れる］で入れられないとき(時間割の外の時刻)は、エラーを帯に出して同じ画面へ戻る。何も変えない" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    before = @group.schedule_slots.count
    back = board_rotation_groups_path(view: "place")

    post add_staff_to_rotation_groups_path, params: { staff_id: @orphan.id, rotation_group_id: @group.id, arrival: "23:00", return_to: back }
    assert_redirected_to back
    assert_not_includes @group.reload.staff_ids, @orphan.id
    assert_equal before, @group.schedule_slots.count

    follow_redirect!
    assert_select ".flash-alert", text: /ローテーションに入れられませんでした。来る時刻は 08:00〜09:30 の間で選んでください。/
    assert_select "#unassigned-pool", { text: /検証未配属次郎/ }, "まだ知らせに残る"
  end

  test "［入れる］で、最後のコマが始まったあとはエラーを帯に出す" do
    travel_to Time.zone.now.change(hour: 9, min: 45)
    post add_staff_to_rotation_groups_path, params: { staff_id: @orphan.id, rotation_group_id: @group.id, return_to: board_rotation_groups_path }
    assert_redirected_to board_rotation_groups_path
    follow_redirect!
    assert_select ".flash-alert", text: /最後のコマが始まっているため/
  end

  test "［入れる］で、出勤していない人はエラーを帯に出す" do
    resting = Staff.create!(name: "検証休み次郎", employee_number: "pool-5")
    post add_staff_to_rotation_groups_path, params: { staff_id: resting.id, rotation_group_id: @group.id, return_to: board_rotation_groups_path }
    assert_redirected_to board_rotation_groups_path
    assert_not_includes @group.reload.staff_ids, resting.id
    follow_redirect!
    assert_select ".flash-alert", text: /出勤していて、どのローテーションにも入っていない人だけ入れられます/
  end

  test "［入れる］で、ローテーションを選ばずに送ったら、選ぶよう帯で案内する" do
    post add_staff_to_rotation_groups_path, params: { staff_id: @orphan.id, rotation_group_id: "", return_to: board_rotation_groups_path }
    assert_redirected_to board_rotation_groups_path
    assert_not RotationGroupStaff.exists?(staff_id: @orphan.id)
    follow_redirect!
    assert_select ".flash-alert", text: "入れるローテーションを選んでください。"
  end

  test "ドラッグ(return_to なし)は今までどおり JSON で答える" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    post add_staff_rotation_group_url(@group), params: { staff_id: @orphan.id, arrival: "23:00" }, as: :json
    assert_response :unprocessable_entity
    assert_equal "来る時刻は 08:00〜09:30 の間で選んでください。", response.parsed_body["message"]
  end

  test "ローテーションの時間割の画面でも、表の上に知らせを出し、［入れる］で追加の流れへ(戻り先はこの画面)" do
    get rotation_group_url(@group)
    assert_select "#unassigned-pool a[href=?]", staffs_path(add: 1, return_to: rotation_group_path(@group)), text: "入れる"
    assert response.body.index("unassigned-pool-note") < response.body.index("matrix-card")
  end
end
