require "test_helper"

# 班の回り方(複数の配置場所を回る / 配置場所は固定)の画面
class RotationStyleScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)

    @gate = Post.create!(name: "検証正門", rotation_type: "multi_post", rotation_group_code: "検証班")
    @east = Post.create!(name: "検証東口", rotation_type: "multi_post", rotation_group_code: "検証班")
    @group = RotationGroup.create!(name: "検証班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)
    @group.post_ids = [ @gate.id, @east.id ]
  end

  test "時間割の設定で、回り方の2択を図つきで選べ、既定は「複数の配置場所を回る」" do
    get edit_settings_rotation_group_url(@group)
    assert_response :success

    assert_select ".rotation-style-option", 2
    assert_select ".rotation-style-option svg.rotation-style-diagram", 2
    assert_select "label.rotation-style-option", text: /複数の配置場所を回る/ do
      assert_select "input[type=radio][name=?][value=rotate][checked]", "rotation_group[rotation_style]"
    end
    assert_select "label.rotation-style-option", text: /配置場所は固定/ do
      assert_select "input[type=radio][name=?][value=stay]", "rotation_group[rotation_style]"
      assert_select "input[value=stay][checked]", 0
    end
    assert_match "休憩回しの人が順に入って", response.body
  end

  test "保存した「配置場所は固定」が選ばれた状態で出る(設定・編集の両方)" do
    @group.update!(rotation_style: :stay)

    get edit_settings_rotation_group_url(@group)
    assert_select "input[type=radio][name=?][value=stay][checked]", "rotation_group[rotation_style]"
    assert_select "input[type=radio][value=rotate][checked]", 0

    get edit_rotation_group_url(@group)
    assert_select "input[type=radio][name=?][value=stay][checked]", "rotation_group[rotation_style]"
  end

  test "班を作る画面にも回り方の2択が出る" do
    get new_rotation_group_url
    assert_response :success
    assert_select "input[type=radio][name=?]", "rotation_group[rotation_style]", 2
    assert_select "input[type=radio][value=rotate][checked]"
  end

  test "班で回さない班(単独・交代なしの配置)の時間割の設定には、回り方を出さない" do
    single = RotationGroup.create!(name: "検証単独", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 30)

    get edit_settings_rotation_group_url(single)
    assert_response :success
    assert_select ".rotation-style-option", 0
  end

  test "「配置場所は固定」の班には、一覧・詳細に札が出て、ほかの班には出ない" do
    get rotation_groups_url
    assert_select ".pill-stay", 0

    @group.update!(rotation_style: :stay)

    get rotation_groups_url
    assert_select "td.cell-main .pill-stay", text: "配置場所は固定"

    get overview_rotation_group_url(@group)
    assert_select ".page-title .pill-stay", text: "配置場所は固定"
  end
end
