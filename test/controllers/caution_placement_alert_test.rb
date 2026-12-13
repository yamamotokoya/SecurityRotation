require "test_helper"

# D(要注意人物)の人を手動で重要な配置場所に入れたときの知らせ(2026-12-04 本番の画面の見直し 8。CautionPlacementAlert の先頭)
# 止めずに入れ、上の帯で知らせる。入れたままの間はカード・時間割のお知らせに残る。共有リンクには出さない
class CautionPlacementAlertTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    Post.destroy_all
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post", important: true)
    @lot = Post.create!(name: "駐車場", required_count: 1, rotation_type: "single_post")
    [ @gate, @lot ].each { |post| post.post_activations.create!(active_date: @date) }
    @careful = Staff.create!(name: "大川", grade_override: "D")
    @plain = Staff.create!(name: "小池")
    # 名札を動かせるのは、その日に出勤している人だけ(RotationsController#update)
    [ @careful, @plain ].each { |staff| staff.work_histories.create!(work_date: @date) }
  end

  def share_page_body
    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    response.body
  end

  test "配置の画面: D の人を重要な配置場所へ動かすと、入れたうえで上の帯で知らせ、カードに注意が残る。共有リンクには出ない" do
    WorkDay.find_or_create_by!(date: @date).update!(assignments: { @gate.id.to_s => [], @lot.id.to_s => [ @careful.id ] }, unassigned_staff_ids: [])

    patch rotation_path, params: { staff_id: @careful.id, from_id: @lot.id.to_s, to_id: @gate.id.to_s }, as: :json
    assert_response :success
    assert_equal "D（要注意）の大川さんを重要な配置場所「正面ゲート」に入れました。", flash[:alert]
    assert_equal [ @careful.id ], WorkDay.find_by!(date: @date).assignments[@gate.id.to_s].map(&:to_i), "止めずに入れる"

    get rotation_path
    assert_select ".flash-alert", text: /D（要注意）の大川さんを重要な配置場所「正面ゲート」に入れました/
    assert_select "[data-post-card='#{@gate.id}'] .caution-member", text: "重要な配置場所に、要注意（D）の大川さんが入っています"
    assert_select "[data-post-card='#{@lot.id}'] .caution-member", 0

    get rotation_path
    assert_select ".flash-alert", 0
    assert_select "[data-post-card='#{@gate.id}'] .caution-member", 1, "読み込み直しても残る"

    body = share_page_body
    assert_no_match "要注意", body
    assert_no_match "大川さんを重要な", body
  end

  test "配置の画面: 重要でない配置場所へ動かしたとき・D でない人を動かしたときは知らせない" do
    WorkDay.find_or_create_by!(date: @date).update!(assignments: { @gate.id.to_s => [ @careful.id ], @lot.id.to_s => [ @plain.id ] }, unassigned_staff_ids: [])

    patch rotation_path, params: { staff_id: @careful.id, from_id: @gate.id.to_s, to_id: @lot.id.to_s, target_slot_id: @plain.id }, as: :json
    assert_response :success
    assert_nil flash[:alert]
  end

  test "配置の画面: 重要な配置場所のあるローテーションの、ほかの配置場所に入れたときも知らせる" do
    @gate.update!(rotation_type: "multi_post", rotation_group_code: "正面")
    @lot.update!(rotation_type: "multi_post", rotation_group_code: "正面")
    WorkDay.find_or_create_by!(date: @date).update!(assignments: { @gate.id.to_s => [ @plain.id ], @lot.id.to_s => [] }, unassigned_staff_ids: [ @careful.id ])

    patch rotation_path, params: { staff_id: @careful.id, from_id: "unassigned", to_id: @lot.id.to_s }, as: :json
    assert_response :success
    assert_equal "D（要注意）の大川さんを、重要な配置場所「正面ゲート」のあるローテーション「正面」に入れました（交代でこの配置場所にも入ります）。", flash[:alert]
  end

  test "時間割の画面: 名札の入れ替えで D の人が重要な配置場所のコマに入ると知らせ、お知らせに残る。共有リンクには出ない" do
    gate_group = RotationGroup.create!(name: "正面ゲート", rotation_type: "single_post", start_time: "09:00", end_time: "10:00", slot_duration_minutes: 30)
    lot_group = RotationGroup.create!(name: "駐車場", rotation_type: "single_post", start_time: "09:00", end_time: "10:00", slot_duration_minutes: 30)
    gate_group.posts << @gate
    lot_group.posts << @lot
    gate_slot = gate_group.schedule_slots.create!(staff: @plain, post: @gate, work_date: @date, slot_type: :duty, start_time: "09:00", end_time: "09:30")
    lot_slot = lot_group.schedule_slots.create!(staff: @careful, post: @lot, work_date: @date, slot_type: :duty, start_time: "09:00", end_time: "09:30")

    patch swap_schedule_slot_path(lot_slot), params: { target_slot_id: gate_slot.id }, as: :json
    assert_response :success
    assert_equal @careful.id, gate_slot.reload.staff_id
    assert_equal "D（要注意）の大川さんを重要な配置場所「正面ゲート」（09:00〜09:30）に入れました。", flash[:alert]

    get rotation_group_url(gate_group)
    assert_select ".qual-status-short", text: /「正面ゲート」（重要）に要注意（D）の大川さんが入っています/

    # 戻すと知らせは出ない(元に戻す道)
    patch swap_schedule_slot_path(gate_slot), params: { target_slot_id: lot_slot.id }, as: :json
    assert_nil flash[:alert]

    patch swap_schedule_slot_path(lot_slot), params: { target_slot_id: gate_slot.id }, as: :json
    body = share_page_body
    assert_no_match "要注意", body
  end
end
