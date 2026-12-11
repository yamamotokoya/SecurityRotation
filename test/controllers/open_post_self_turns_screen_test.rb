require "test_helper"

# 配置の画面で、ローテーションの無い日の必要な時間のある交代ありの配置(作り手の決め 2026-12-11。Post の先頭の「必要な時間」の (B))は、
# 時間割と同じく、その配置場所のスタッフが交代で入ると分かり、休憩の見込みが出る
class OpenPostSelfTurnsScreenTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: false)
    @a = Post.create!(name: "配置a", required_count: 1, rotation_type: "single_post", need_start: "10:00", need_end: "17:00")
    @b = Post.create!(name: "配置b", required_count: 1, rotation_type: "fixed", need_start: "16:30", need_end: "17:00")
    [ @a, @b ].each { |post| post.post_activations.create!(active_date: Date.current) }
    %w[一郎 二郎].each { |name| Staff.create!(name:).work_histories.create!(work_date: Date.current) }
    post daily_plan_rotation_path, params: { policy: "standard" }
  end

  test "交代ありの配置のカードには、その配置場所のスタッフが交代で入ると出て、休憩の見込みが出る(休憩中の人が入るとは出さない)" do
    get rotation_path

    assert_select "#post-card-#{@a.id} .post-card-meta", text: "10:00〜17:00は、この配置場所のスタッフが交代で入ります（ほかの時間は休憩）"
    assert_select "#post-card-#{@a.id} .post-card-meta", text: "この時間の休憩中のスタッフが配置されます。", count: 0
    assert_select "#post-card-#{@a.id} .rest-forecast", text: /休憩の見込み 約\d+%/
    assert_select "#post-card-#{@a.id}", text: /人足りない/, count: 0
    assert_select ".caution-list li", text: /休憩中の人がいないため空いています/, count: 0
  end
end
