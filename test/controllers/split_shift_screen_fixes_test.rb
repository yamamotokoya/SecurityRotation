require "test_helper"

# 勤務を分ける(SiteShift の先頭)の画面の直し(2026-12-11 レビューとテストで見つかった所)。
# 別のタブで勤務を切り替えたあとのコマの操作・名札のドラッグの勤務・作り直す範囲の確かめの文・共有リンクの全体の休憩回し・出勤登録の文
class SplitShiftScreenFixesTest < ActionDispatch::IntegrationTest
  setup do
    @site = sites(:one)
    @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    WorkHistory.unscoped.delete_all
    ScheduleSlot.unscoped.delete_all
    @date = Date.current
  end

  def split!
    Current.set(site: @site) do
      @early = SiteShift.create!(site: @site, start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00"), position: 0)
      @late = SiteShift.create!(site: @site, start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
    end
  end

  def attend!(staff, shift)
    Current.set(site: @site) { assert staff.attend_on!(@date, shift) }
  end

  def group_for(shift, name)
    RotationGroup.unscoped.create!(site: @site, site_shift: shift, name:, rotation_type: "single_post",
                                   start_time: "09:00", end_time: "10:00", slot_duration_minutes: 30)
  end

  def slot_for(group, staff, start = "09:00", finish = "09:30")
    ScheduleSlot.unscoped.create!(rotation_group: group, staff:, post: posts(:one), work_date: @date,
                                  start_time: start, end_time: finish, slot_type: :duty)
  end

  # ---- 1. 別のタブで勤務を切り替えたあとのコマの操作 ----

  test "別のタブで遅番に切り替えたあとでも、早番のコマを動かせる" do
    split!
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @early)
    group = group_for(@early, "正門")
    first = slot_for(group, staffs(:one))
    second = slot_for(group, staffs(:two), "09:30", "10:00")

    sign_in_as users(:one)
    get board_rotation_groups_path(shift: @early.id)
    get board_rotation_groups_path(shift: @late.id) # 別のタブで遅番を開いた
    patch swap_schedule_slot_path(first), params: { target_slot_id: second.id }, as: :json
    assert_response :success
    assert_equal staffs(:two).id, first.reload.staff_id
    assert_equal staffs(:one).id, second.reload.staff_id
  end

  test "別の勤務のコマとは入れ替えない。ほかの現場のコマは見つからない" do
    split!
    early_slot = slot_for(group_for(@early, "正門"), staffs(:one))
    late_slot = slot_for(group_for(@late, "正門"), staffs(:two))
    sign_in_as users(:one)
    patch swap_schedule_slot_path(early_slot), params: { target_slot_id: late_slot.id }, as: :json
    assert_response :unprocessable_entity
    assert_equal "別の勤務の時間割とは入れ替えられません。", response.parsed_body["message"]

    other_group = RotationGroup.unscoped.create!(site: sites(:two), name: "よそ", rotation_type: "single_post",
                                                 start_time: "09:00", end_time: "10:00", slot_duration_minutes: 30)
    other_slot = ScheduleSlot.unscoped.create!(rotation_group: other_group, staff: staffs(:two), work_date: @date,
                                               start_time: "09:00", end_time: "09:30", slot_type: :rest)
    patch swap_schedule_slot_path(other_slot), params: { target_slot_id: early_slot.id }, as: :json
    assert_response :not_found
  end

  # ---- 2. 名札のドラッグ(PATCH /rotation) ----

  test "画面に今の勤務を書いておき(ドラッグで送る shift)、分けていない現場では書かない" do
    sign_in_as users(:one)
    get rotation_path
    assert_select "meta[name='site-shift']", 0
    split!
    get rotation_path(shift: @late.id)
    assert_select "meta[name='site-shift'][content=?]", @late.id.to_s
  end

  test "名札を動かせるのは、その勤務に出勤している人だけ" do
    split!
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @late)
    Current.set(site: @site, site_shift: @early) do
      WorkDay.for(@date).update!(assignments: { posts(:one).id.to_s => [ staffs(:one).id ] }, unassigned_staff_ids: [])
    end
    sign_in_as users(:one)
    patch rotation_path, params: { staff_id: staffs(:two).id, from_id: "unassigned", to_id: posts(:one).id.to_s, shift: @early.id }, as: :json
    assert_response :unprocessable_entity
    assert_match "早番に出勤していない人は動かせません", response.parsed_body["message"]

    patch rotation_path, params: { staff_id: staffs(:one).id, from_id: posts(:one).id.to_s, to_id: posts(:two).id.to_s, shift: @early.id }, as: :json
    assert_response :success
  end

  test "分けていない現場でも、その日に出勤していない人は動かせない" do
    staffs(:one).work_histories.create!(work_date: @date)
    WorkDay.find_or_create_by!(date: @date).update!(assignments: { posts(:one).id.to_s => [ staffs(:one).id ] }, unassigned_staff_ids: [])
    sign_in_as users(:one)
    patch rotation_path, params: { staff_id: staffs(:one).id, target_slot_id: staffs(:two).id, from_id: posts(:one).id.to_s, to_id: "unassigned" }, as: :json
    assert_response :unprocessable_entity
    assert_match "本日に出勤していない人は動かせません", response.parsed_body["message"]
    assert_equal [ staffs(:one).id ], WorkDay.find_by!(date: @date).assignments[posts(:one).id.to_s].map(&:to_i)
  end

  # ---- 3. 作り直す範囲 ----

  test "配置の画面の作るボタンは今の勤務を付けて送り、確かめの文に勤務の名前を書く" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    get rotation_path(shift: @early.id)
    assert_select "form[action='#{daily_plan_rotation_path}'] input[name='shift'][value=?]", @early.id.to_s
    assert_select "form[action='#{daily_plan_rotation_path}'] [data-turbo-confirm*='早番の配置と時間割を作ります（ほかの勤務は変わりません）']"
  end

  test "出勤登録の［配置から時間割まで作る］は、全部の勤務を作ると確かめる" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    get staffs_path
    assert_select "form.daily-plan-form[data-turbo-confirm*='全部の勤務（早番・遅番）の配置と時間割を作ります']"
    assert_select "form.daily-plan-form input[name='shift']", 0
  end

  test "配置の画面の勤務のタブから作ると、その勤務だけを作る" do
    skip "DailyPlanBuilder の only_shift(rotation-logic)を待つ" unless DailyPlanBuilder.instance_method(:initialize).parameters.any? { |_, name| name == :only_shift }

    split!
    Current.set(site: @site) { posts(:one).update!(base_post: true) }
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @late)
    sign_in_as users(:one)
    post daily_plan_rotation_path, params: { shift: @early.id }
    assert RotationGroup.unscoped.where(site: @site, site_shift_id: @early.id).exists?
    assert_not ScheduleSlot.unscoped.where(rotation_group_id: RotationGroup.unscoped.where(site_shift_id: @late.id).select(:id)).exists?,
               "遅番は作らない"
  end

  # ---- 5・6. 出勤登録 ----

  test "前の日に写せる人が0人なら、0人の文は出さず、勤務を選ぶよう知らせるだけ" do
    split!
    WorkHistory.create!(site: @site, staff: staffs(:two), work_date: @date - 1) # 分ける前の出勤
    sign_in_as users(:one)
    get staffs_path
    assert_select ".previous-attendance", text: /0人/, count: 0
    assert_select ".previous-attendance-undecided", text: "1人は勤務が決まっていないので、スイッチで選んでください。"
  end

  test "分けた現場の「休みの人を全て出勤にする」の横は、どの勤務にも出勤していない人の数" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    get staffs_path
    resting = css_select("input[name='staff_ids[]'][data-resting='true']").size
    assert_equal css_select(".attendance-row").size - 1, resting
    assert_select ".attendance-card-head .switch-meta", text: "#{resting}名"
  end

  # 早番にまとめて出勤にしたあと、同じ人を遅番に選べなかった(2026-12-23 作り手の指摘)
  test "分けた現場では、1つの勤務に出勤の人にも、まだ入っていない勤務のためのチェック欄が出る" do
    split!
    @late.update!(start_time: Time.zone.parse("15:00")) # 早番と重ならない
    attend!(staffs(:one), @early)
    attend!(staffs(:two), @early)
    attend!(staffs(:two), @late)
    sign_in_as users(:one)
    get staffs_path
    assert_select "#pick_staff_#{staffs(:one).id}[data-shift-ids='#{@early.id}'][data-resting='false']"
    assert_select "#pick_staff_#{staffs(:two).id}", 0 # 全部の勤務に入っている

    post attend_staffs_path, params: { staff_ids: [ staffs(:one).id ], site_shift_id: @late.id }
    assert_equal [ @early.id, @late.id ].sort, WorkHistory.unscoped.where(staff: staffs(:one), work_date: @date).pluck(:site_shift_id).sort
  end

  # ---- 7. 文の終わり・何も変えない保存 ----

  test "重なる勤務で断った理由は「。」で終わる" do
    split!
    attend!(staffs(:one), @early)
    sign_in_as users(:one)
    patch attendance_staff_path(staffs(:one)), params: { site_shift_id: @late.id, on: "1" }
    assert_match(/時間が重なる勤務には入れられません。\z/, flash[:alert])
  end

  test "勤務の分け方を何も変えずに保存したら、変わっていないと知らせる" do
    split!
    sign_in_as users(:one)
    rows = { "0" => { id: @early.id, start_time: "06:00", end_time: "15:00", auto_name: "1", _destroy: "0" },
             "1" => { id: @late.id, start_time: "14:00", end_time: "23:00", auto_name: "1", _destroy: "0" } }
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: rows } }
    assert_equal "勤務は変わっていません。", flash[:notice]

    rows["1"][:end_time] = "22:00"
    patch site_shifts_path(@site), params: { site: { split: "1", site_shifts_attributes: rows } }
    assert_equal "勤務を保存しました。", flash[:notice]
  end

  # ---- 4. 共有リンクの全体の休憩回し ----

  test "共有リンクの全体の休憩回しは、勤務ごとに、その勤務の見出しの中に出す" do
    split!
    early_group = group_for(@early, "正門")
    late_group = group_for(@late, "駐車場")
    slot_for(early_group, staffs(:one))
    slot_for(late_group, staffs(:two))
    # 勤務ごとのまとまりの記録(日の行に勤務をまたいで並ぶ)
    SharedReliefScheduler.save!(@site.id, @date, { "shared" => [
      { "group_ids" => [ early_group.id ], "regulars" => {}, "reliever_ids" => [ staffs(:one).id ] },
      { "group_ids" => [ late_group.id ], "regulars" => {}, "reliever_ids" => [ staffs(:two).id ] }
    ] })
    token = Current.set(site: @site) { WorkDay.day_row(@date).tap(&:issue_share_token!).share_token }
    get shared_schedule_path(token)
    assert_response :success
    order = css_select(".shared-shift-head, .shared-relief-group h2").map { |el| el.text.squish }
    assert_equal [ "早番 06:00〜15:00", "全体の休憩回し", "遅番 14:00〜23:00", "全体の休憩回し" ], order
  end

  test "共有リンク: 遅番の全体の休憩回しの人が早番では班の人なら、早番の表は班の表に出す(遅番の記録を早番に混ぜない)" do
    split!
    early_group = group_for(@early, "正門")
    late_group = group_for(@late, "駐車場")
    slot_for(early_group, staffs(:one))
    slot_for(late_group, staffs(:one))
    SharedReliefScheduler.save!(@site.id, @date, { "shared" => [
      { "group_ids" => [ late_group.id ], "regulars" => {}, "reliever_ids" => [ staffs(:one).id ] }
    ] })
    token = Current.set(site: @site) { WorkDay.day_row(@date).tap(&:issue_share_token!).share_token }
    get shared_schedule_path(token)
    assert_response :success
    order = css_select(".shared-shift-head, .shared-group h2, .shared-relief-group h2").map { |el| el.text.squish }
    assert_equal [ "早番 06:00〜15:00", "正門", "遅番 14:00〜23:00", "全体の休憩回し" ], order
  end
end
