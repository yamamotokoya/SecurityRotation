require "test_helper"

# 現場の始業・終業(Site の先頭)。新しく作るローテーション・配置場所の時刻の初めの値になる
class SiteHoursTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @site = sites(:one)
  end

  test "決めていない現場は、今までどおり 8:00〜17:00 で作る" do
    @site.update!(start_time: nil, end_time: nil)
    get new_rotation_group_url
    assert_select "input[name='rotation_group[start_time]'][value^=?]", "08:00"
    assert_select "input[name='rotation_group[end_time]'][value^=?]", "17:00"
  end

  test "新しいローテーションと交代ありの配置は、現場の始業・終業から始まる" do
    @site.update!(start_time: "09:00", end_time: "18:00")
    get new_rotation_group_url
    assert_select "input[name='rotation_group[start_time]'][value^=?]", "09:00"
    assert_select "input[name='rotation_group[end_time]'][value^=?]", "18:00"

    post posts_url, params: { post: { name: "通用口", required_count: 1, rotation_type: "single_post" } }
    assert_equal "09:00〜18:00", RotationGroup.find_by!(name: "通用口").hours_label

    # 一覧では、必要な時間が空なら始業・終業を入れて見せる。そのまま保存しても空(一日中)のまま
    gate = Post.find_by!(name: "通用口")
    get manage_posts_url
    assert_select "input[name='post[need_start]'][id='need_post_#{gate.id}_start'][value='09:00']"
    assert_select "input[name='post[need_end]'][id='need_post_#{gate.id}_end'][value='18:00']"
    patch post_url(gate), params: { inline: "1", post: { need_start: "09:00", need_end: "18:00" } }
    assert gate.reload.all_day?
    patch post_url(gate), params: { inline: "1", post: { need_start: "09:00", need_end: "12:00" } }
    assert_equal "09:00〜12:00", gate.reload.need_label
  end

  test "会社の設定で始業・終業を変えられる。変えても、もう作ったローテーションの時刻は変えない" do
    group = RotationGroup.create!(name: "東口", rotation_type: "multi_post", start_time: "08:00", end_time: "17:00", slot_duration_minutes: 30)
    patch organization_site_url(@site), params: { site: { name: @site.name, start_time: "22:00", end_time: "06:00" } }
    assert_redirected_to organization_url
    assert_equal "22:00〜翌06:00", @site.reload.hours_label
    assert_equal "08:00〜17:00", group.reload.hours_label

    patch organization_site_url(@site), params: { site: { name: @site.name, start_time: "09:00", end_time: "" } }
    assert_match "両方とも入れてください", flash[:alert]
    assert_equal "22:00〜翌06:00", @site.reload.hours_label

    patch organization_site_url(@site), params: { site: { name: @site.name, start_time: "", end_time: "" } }
    assert_not @site.reload.hours_set?
  end
end
