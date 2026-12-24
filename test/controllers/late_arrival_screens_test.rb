require "test_helper"

# 当日の朝に足した人の来る時刻(RotationGroupStaff#arrival_minute。ROADMAP 2-14 の3)を、時間割の画面の操作で守る
class LateArrivalScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    travel_to Time.zone.now.change(hour: 8, min: 40)
    @date = Date.current
    @post = Post.create!(name: "来る時刻の入口", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    @group = RotationGroup.create!(name: "来る時刻の入口", start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @post.id ]
    @first, @second = %w[朝の一郎 朝の二郎].map { |name| attend(name) }
    @group.set_staffs_on!(@date, [ @first.id, @second.id ])
    RotationScheduleGenerator.new(@group, date: @date).call
  end

  def attend(name) = Staff.create!(name:).tap { |staff| staff.work_histories.create!(work_date: @date) }
  def membership(group, staff) = group.rotation_group_staffs.find_by(staff:, work_date: @date)

  def add_late(name = "遅れの加藤")
    attend(name).tap do |staff|
      post add_staff_rotation_group_url(@group), params: { staff_id: staff.id }
      assert_response :success
    end
  end

  test "足した人の来る時刻を、時間割の表の名前の近くに出す(共有リンクの画面には出さない)" do
    add_late
    get rotation_group_url(@group)
    assert_select ".staff-arrival", text: "09:00〜"
    get board_rotation_groups_url
    assert_select ".person-staff .staff-arrival", text: "09:00〜"
  end

  test "来る前の空いたマスは、人ごとの表と共有リンクの画面で「開始前」と薄く出す(本当の空きと見分ける)" do
    kato = add_late
    get board_rotation_groups_url
    assert_select ".person-whole .person-cell-outside[title='遅れの加藤さんの勤務の時間の前です'] .person-cell-outside-label", text: "開始前", count: 2
    # ほかの(フィクスチャの)ローテーションが10:00より後まで続くので、このローテーションの人の10:00からは「終了後」
    assert_select ".person-cell-outside[title='朝の一郎さんの勤務の時間の後です'] .person-cell-outside-label", text: "終了後"

    token = WorkDay.for(@date).tap(&:issue_share_token!).share_token
    delete session_url
    get shared_schedule_url(token)
    assert_response :success
    assert_select ".shared-outside", text: "開始前", count: 2
    assert_includes @group.slots_on(@date).map(&:staff_id), kato.id
  end

  test "名札の担当を変えて来る時刻より前のコマに入れたときは、止めずに帯で知らせる" do
    kato = add_late
    early = @group.slots_on(@date).find { |slot| slot.start_label == "08:00" && slot.staff_id == @first.id }
    patch schedule_slot_url(early), params: { schedule_slot: { staff_id: kato.id } }, as: :json
    assert_response :success
    assert_equal kato.id, early.reload.staff_id
    assert_equal "「遅れの加藤」さんは09:00から来る予定です。", flash[:alert]
  end

  test "足した人の入れるコマが無いときは、足す前に戻して「この時刻からは入れるコマがありません」と案内する" do
    gate = Post.create!(name: "交代なしの門", required_count: 1, rotation_type: "fixed").tap { |p| p.post_activations.create!(active_date: @date) }
    fixed = RotationGroup.for_post!(gate)
    fixed.update!(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"))
    fixed.set_staffs_on!(@date, [ attend("門の人").id ])
    RotationScheduleGenerator.new(fixed, date: @date).call
    before = fixed.slots_on(@date).count
    extra = attend("門の追加")

    post add_staff_rotation_group_url(fixed), params: { staff_id: extra.id }
    assert_response :unprocessable_entity
    assert_equal "この時刻からは入れるコマがありません。", response.parsed_body["message"]
    assert_nil membership(fixed, extra), "ローテーションには入れない"
    assert_equal before, fixed.slots_on(@date).count
  end

  test "時間割を作れなかったときは、足す前に戻して案内する" do
    empty = RotationGroup.create!(name: "配置場所の無いローテーション", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                  end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    staff = attend("作れない人")
    post add_staff_rotation_group_url(empty), params: { staff_id: staff.id }
    assert_response :unprocessable_entity
    assert_equal "時間割の作り直しに失敗しました。", response.parsed_body["message"]
    assert_nil membership(empty, staff)
  end

  test "時間割がまだ無いローテーションに来る時刻を選んで足すと、時刻を残して、その時刻から入る。空けたら最初から" do
    travel_to Time.zone.now.change(hour: 7, min: 0)
    gate = Post.create!(name: "まだの入口", required_count: 1, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: @date) }
    fresh = RotationGroup.for_post!(gate)
    fresh.update!(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    late = attend("予定の人")

    post add_staff_rotation_group_url(fresh), params: { staff_id: late.id, arrival: "23:00" }
    assert_equal "来る時刻は 08:00〜09:30 の間で選んでください。", response.parsed_body["message"]

    post add_staff_rotation_group_url(fresh), params: { staff_id: late.id, arrival: "09:00" }
    assert_response :success
    assert_equal 9 * 60, membership(fresh, late).arrival_minute
    assert_equal %w[09:00 09:30], fresh.slots_on(@date).where(staff: late).map(&:start_label).sort

    early = attend("最初からの人")
    post add_staff_rotation_group_url(fresh), params: { staff_id: early.id, arrival: "" }
    assert_response :success
    assert_nil membership(fresh, early).arrival_minute
    assert_equal %w[09:00 09:30], fresh.slots_on(@date).where(staff: late).map(&:start_label).sort, "作り直しても予定の人は 09:00 から"
  end

  test "来る時刻の欄(出勤登録の［時間割に追加］)に、選べる範囲(始業〜最後のコマの始まり)を付ける" do
    ScheduleSlot.where.not(rotation_group: @group).where(work_date: @date).delete_all
    attend("未配属の人")
    get staffs_path(add: 1, return_to: rotation_group_path(@group))
    assert_select ".schedule-add input[type=time][name=arrival][min='08:00'][max='09:30']"
  end
end
