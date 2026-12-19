require "test_helper"

# 配置場所の登録・編集の画面(posts/manage)で、交代ありの配置場所にチェックを付けて
# ［選んだ配置場所でローテーションを作る］を押すと、ローテーションを作る画面が、選んだ配置場所に
# チェックが入った状態・名前もつないだ状態で開く(RotationGroupsController#new。2026-11-28)
class MakeRotationFromPostsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post")
    @desk = Post.create!(name: "受付", rotation_type: "single_post")
    @room = Post.create!(name: "救護室", rotation_type: "fixed")
  end

  test "交代ありでローテーションに入っていない配置場所だけにチェックを出し、作る画面へ送る" do
    get manage_posts_url
    assert_response :success
    assert_select "form#make-rotation-form[action=?][method=get]", new_rotation_group_path
    assert_select ".manage-list + .make-rotation-actions button[form=make-rotation-form]", text: "選んだ配置場所でローテーションを作る"
    assert_select "input.manage-pick[value=?]", @gate.id.to_s
    assert_select "input.manage-pick[value=?]", @desk.id.to_s
    assert_select "input.manage-pick[value=?]", @room.id.to_s, { count: 0 }, "交代なしの配置はローテーションに入れられない"
  end

  test "選んだ配置場所にチェックが入り、名前もつないだ状態でローテーションを作る画面が開き、そのまま作れる" do
    get new_rotation_group_url, params: { post_ids: [ @gate.id, @desk.id ] }
    assert_response :success
    assert_select "input[name='rotation_group[name]'][value=?]", "受付・正面ゲート"
    assert_select "input#cycle_post_#{@gate.id}[checked]"
    assert_select "input#cycle_post_#{@desk.id}[checked]"

    assert_difference -> { RotationGroup.count }, 1 do
      post rotation_groups_url, params: { rotation_group: { name: "受付・正面ゲート", start_time: "08:00", end_time: "17:00",
                                                            slot_duration_minutes: 30, post_ids: [ @gate.id, @desk.id ] } }
    end
    assert_equal "受付・正面ゲート", @gate.reload.rotation_group_code
  end

  test "1カ所しか選んでいないときは、配置場所の画面へ戻して知らせる" do
    get new_rotation_group_url, params: { post_ids: [ @gate.id ] }
    assert_redirected_to manage_posts_url(anchor: "make-rotation")
    assert_match "2カ所以上選んでください", flash[:alert]

    get new_rotation_group_url, params: { post_ids: [ "" ] }
    assert_redirected_to manage_posts_url(anchor: "make-rotation")

    get new_rotation_group_url, params: { from: "manage" }
    assert_redirected_to manage_posts_url(anchor: "make-rotation"), "何も選ばずに押したときも知らせる"
  end

  test "交代ありの配置場所が1カ所以下なら、チェックもボタンも出さない" do
    Post.where.not(id: @gate.id).update_all(rotation_type: "fixed", rotation_group_code: nil)
    get manage_posts_url
    assert_select "#make-rotation", count: 0
    assert_select ".make-rotation-actions", count: 0
    assert_select "input.manage-pick", count: 0
  end
end
