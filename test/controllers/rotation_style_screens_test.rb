require "test_helper"

# 班の回り方(複数の配置場所を回る / 配置場所は固定)の画面。
# 2026-11-21 から「配置場所は固定」は画面から選べない(ローテーションはいつも交代しながら回る)。
# 今ある stay の班はそのまま動くが、回り方の選択・札は出さない
class RotationStyleScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)

    @gate = Post.create!(name: "検証正門", rotation_type: "multi_post", rotation_group_code: "検証班")
    @east = Post.create!(name: "検証東口", rotation_type: "multi_post", rotation_group_code: "検証班")
    @group = RotationGroup.create!(name: "検証班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @gate.id, @east.id ]
  end

  test "時間割の設定・編集・作る画面に、回り方の選択は出ない" do
    [ edit_settings_rotation_group_url(@group), edit_rotation_group_url(@group), new_rotation_group_url ].each do |url|
      get url
      assert_response :success
      assert_select "input[name=?]", "rotation_group[rotation_style]", 0
      assert_select ".rotation-style-option", 0
      assert_no_match "配置場所は固定", response.body
    end
  end

  test "「配置場所は固定」の班でも、一覧・詳細に回り方の札は出ない" do
    @group.update!(rotation_style: :stay)

    get rotation_groups_url
    assert_response :success
    assert_select ".pill-stay", 0
    assert_no_match "配置場所は固定", response.body

    get overview_rotation_group_url(@group)
    assert_response :success
    assert_select ".pill-stay", 0
  end
end
