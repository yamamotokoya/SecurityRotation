require "test_helper"

# 人が足りない日(出勤3人・必要4人)に、時間割でローテーションの配置場所が空いたら、時間割の画面と配置の画面で分かる
# (PostGapBook。新しく使い始めた人の目線の確かめ 2026-12-11。閉場の見回りの空きだけが出ていた)
class PostGapScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    sites(:one).update!(start_time: "09:00", end_time: "17:00", shared_relief: false)
    [ [ "入口", "multi_post", "入口・出口", nil, nil ], [ "出口", "multi_post", "入口・出口", nil, nil ],
      [ "休憩所前", "multi_post", "入口・出口", "12:00", "13:00" ], [ "閉場の見回り", "single_post", nil, "16:30", "17:00" ],
      [ "救護室", "fixed", nil, nil, nil ] ].each do |name, type, code, from, to|
      Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1, need_start: from.to_s, need_end: to.to_s)
          .post_activations.create!(active_date: Date.current)
    end
    %w[佐藤 伊藤 山本].each { |name| Staff.create!(name:).work_histories.create!(work_date: Date.current) }
    post daily_plan_rotation_path, params: { policy: "standard" }
    @gap_posts = PostGapBook.new(Date.current).gaps.map(&:post).uniq
  end

  test "時間割の画面: ローテーションの配置場所がだれもいない時間を、お知らせに出す" do
    assert @gap_posts.any?
    get board_rotation_groups_path
    @gap_posts.each do |post|
      assert_select ".notice-item", text: /「#{post.name}」の\d\d:\d\d〜\d\d:\d\dはだれも入っていません/
    end
  end

  test "配置の画面: 時間割で空いている配置場所と、出勤者が足りないことを、気をつけることに出す" do
    get rotation_path
    @gap_posts.each do |post|
      assert_select ".caution-list li", text: /#{post.name}.*時間割では、「#{post.name}」の.*はだれも入っていません/m
    end
    assert_select ".caution-list li", text: /閉場の見回り.*時間割では、16:30〜17:00 は休憩中の人がいないため空いています/m
    assert_select ".caution-list li", text: /出勤者が1人足りません（必要 4人 ／ 出勤 3人）/
  end
end
