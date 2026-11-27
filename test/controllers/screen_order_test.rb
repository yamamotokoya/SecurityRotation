require "test_helper"

# 時間割の画面(全部の班)とスタッフ向けの共有画面の表の並びを、配置の画面にそろえる。
# 配置の画面: 班で回す班(班の配置場所のうち先に登録した順)→ 単独の配置場所(登録した順)
class ScreenOrderTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    # 名前の順(あいうえお順)と、登録した順・配置の画面の順がずれるようにする
    @gate = Post.create!(name: "正門荷物検査", required_count: 1, rotation_type: "single_post")
    @ike = Post.create!(name: "池之端門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園")
    @benten = Post.create!(name: "弁天門", required_count: 1, rotation_type: "single_post")
    @patrol = Post.create!(name: "巡回", required_count: 1, rotation_type: "multi_post", rotation_group_code: "東園")
    [ @gate, @ike, @benten, @patrol ].each { |post| post.post_activations.create!(active_date: Date.current) }
    %w[一郎 二郎 三郎 四郎 五郎].each { |name| Staff.create!(name: name).work_histories.create!(work_date: Date.current) }

    post daily_plan_rotation_path, params: { policy: "standard" }
    post generate_by_code_rotation_groups_path
  end

  # 配置の画面に並ぶ順: 班「東園」→ 正門荷物検査 → 弁天門
  EXPECTED = [ "東園", "正門荷物検査", "弁天門" ].freeze

  test "配置の画面は、班 → 単独の配置場所(登録した順)に並ぶ" do
    get rotation_path
    titles = css_select(".cluster-title, .post-card-solo .post-card-title h3").map { |el| el.text.strip }
    assert_equal EXPECTED, titles.map { |t| EXPECTED.find { |name| t.include?(name) } }
  end

  test "時間割の画面の表は、配置の画面と同じ順に並ぶ" do
    get board_rotation_groups_path(view: "place")
    assert_response :success
    assert_equal EXPECTED, css_select(".matrix-board .header-main h2").map { |el| el.text.strip }.first(3)
  end

  test "共有画面の表も、配置の画面と同じ順に並ぶ" do
    post share_link_path
    token = WorkDay.find_by!(date: Date.current).share_token
    get shared_schedule_path(token)
    assert_response :success
    assert_equal EXPECTED, css_select(".shared-group h2").map { |el| el.text.strip }.first(3)
  end

  test "並べるときに、配置場所ごとに「その日の使い方」を読みに行かない" do
    sorter = Object.new.extend(RotationDisplayOrder)
    groups = RotationGroup.all.to_a
    # 配置場所の数によらず、配置場所・その日の使い方・班の配置場所の3回で済む
    # (並べるだけなので、基本の配置場所を埋めるかの確かめもしない)
    assert_queries_count(3) { sorter.send(:sort_groups_like_rotation, groups, Date.current) }
  end
end
