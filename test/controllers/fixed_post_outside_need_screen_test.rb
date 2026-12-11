require "test_helper"

# 配置の画面で、交代なしの配置(必要な時間が一日中でなく、休憩の時間を決めていないもの)の人は、必要な時間の外は
# ほかの配置場所の交代・休憩回しに入る(RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」)ことが分かる
class FixedPostOutsideNeedScreenTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: false)
    @a = Post.create!(name: "配置a", required_count: 1, rotation_type: "single_post")
    @b = Post.create!(name: "配置b", required_count: 1, rotation_type: "fixed", need_start: "16:30", need_end: "17:00")
    [ @a, @b ].each { |post| post.post_activations.create!(active_date: Date.current) }
    %w[一郎 二郎].each { |name| Staff.create!(name:).work_histories.create!(work_date: Date.current) }
    post daily_plan_rotation_path, params: { policy: "standard" }
  end

  test "交代ありの配置は休憩0と出さず、交代なしの配置のカードには、必要な時間の外はほかの配置場所に入ると出る" do
    get rotation_path

    assert_select "#post-card-#{@a.id} .rest-forecast-none", count: 0
    assert_select "#post-card-#{@a.id} .rest-forecast", text: /休憩の見込み 約\d+%/
    assert_select "#post-card-#{@b.id} .rest-forecast-fixed", text: /必要な時間（16:30〜17:00）の外は、ほかの配置場所の交代と休憩回しに入ります/
    assert_select "#post-card-#{@b.id} .rest-forecast-fixed", text: /時間割の画面で入れてください/, count: 0
    assert_select ".caution-list li", text: /休憩が0になります/, count: 0
    assert_select ".caution-list li", text: /配置b.*時間割の画面で入れてください/m, count: 0
  end
end
