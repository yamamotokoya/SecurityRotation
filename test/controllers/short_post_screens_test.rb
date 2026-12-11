require "test_helper"

# 必要な時間が1コマ以内の配置場所(短い配置。作り手の決め 2026-12-11。Post の先頭の「必要な時間」の (D))は、
# 交代なしの配置でも、その時間に休憩中のスタッフが入ると、配置の画面と配置場所の登録・編集で分かる
class ShortPostScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: false)
    @a = Post.create!(name: "配置A", required_count: 1, rotation_type: "single_post", need_start: "10:00", need_end: "16:30")
    @b = Post.create!(name: "配置B", required_count: 1, rotation_type: "fixed", need_start: "16:00", need_end: "16:30")
    @c = Post.create!(name: "配置C", required_count: 1, rotation_type: "fixed", need_start: "16:30", need_end: "17:00")
    [ @a, @b, @c ].each { |post| post.post_activations.create!(active_date: Date.current) }
    %w[一郎 二郎].each { |name| Staff.create!(name:).work_histories.create!(work_date: Date.current) }
  end

  test "配置の画面: 短い交代なしの配置のカードは、休憩中のスタッフが入ると出て、人数の不足にしない。時間割は空かない" do
    post daily_plan_rotation_path, params: { policy: "standard" }
    get rotation_path

    [ @b, @c ].each do |post|
      assert_select "#post-card-#{post.id} .post-card-meta", text: "#{post.need_label}は短い配置なので、この時間の休憩中のスタッフが配置されます。"
      assert_select "#post-card-#{post.id}", text: /人足りない/, count: 0
    end
    assert_select ".caution-list li", text: /休憩中の人がいないため空いています/, count: 0
    assert_select "body", text: /人足りない/, count: 0
  end

  test "配置場所の編集: 短い配置なら、配置タイプが効かないことを出す。長い配置では隠しておく" do
    get edit_post_path(@c)
    assert_select ".short-post-note:not([hidden])", text: /30分（1コマ）以内の短い配置なので/
    get edit_post_path(@a)
    assert_select ".short-post-note[hidden]"
  end
end
