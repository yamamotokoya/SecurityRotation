require "test_helper"

# 配置の画面で、ローテーションの中の配置場所を「通常の配置」と「特定時間の配置」(Post#spot?。必要な時間が
# そのローテーションの始業〜終業の50%以下)に分けて出す。特定時間の配置には、その時間の休憩中のスタッフが入る
class SpotPostScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all # ほかの配置場所はこの日は使わない
    sites(:one).update!(start_time: "08:30", end_time: "17:00", shared_relief: false)
    RotationGroup.create!(name: "西園", rotation_type: "multi_post", start_time: Time.zone.parse("08:30"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    @gate = place("正面ゲート")
    @lot = place("駐車場")
    @staffs = %w[一郎 二郎 三郎 永井].map { |name| Staff.create!(name: name).tap { |s| s.work_histories.create!(work_date: Date.current) } }
  end

  def place(name, from: nil, to: nil)
    Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "西園", required_count: 1, need_start: from.to_s, need_end: to.to_s)
      .tap { |post| post.post_activations.create!(active_date: Date.current) }
  end

  def plan! = post(daily_plan_rotation_path, params: { policy: "standard" })

  test "特定時間の配置は小見出しの下に出し、名札の欄を出さず、休憩中のスタッフが入ると書く" do
    closing = place("ビバリウム閉館", from: "16:00", to: "16:30")
    plan!
    get rotation_path

    assert_select ".cluster-card .spot-posts .spot-posts-title", text: "特定時間の配置"
    assert_select ".spot-posts #post-card-#{closing.id}" do
      assert_select ".post-card-spot-need", text: "必要 1人（16:00〜16:30）"
      assert_select ".post-card-meta", text: "この時間の休憩中のスタッフが配置されます。"
      assert_select "a.post-card-edit", text: "編集"
      assert_select "ul.slot-list-container", count: 0
      assert_select ".pill-ok, .pill-warn", count: 0
    end
    # 通常の配置のカードは、特定時間の配置の欄より前(小見出しの外)に、名札の欄つきで出る
    assert_select ".spot-posts #post-card-#{@gate.id}", count: 0
    assert_select "#post-card-#{@gate.id} ul.slot-list-container"
    assert_operator response.body.index("post-card-#{@gate.id}\""), :<, response.body.index("spot-posts-title")
    # 見出しの数は通常の配置だけ
    assert_select ".cluster-status", text: /2カ所を順に回る/
  end

  test "特定時間の配置に人が入ったままのデータでも崩れず、名前と組み直せば休憩回しに移ることを出す" do
    closing = place("ビバリウム閉館", from: "16:00", to: "16:30")
    plan!
    work_day = WorkDay.find_by!(date: Date.current)
    nagai = @staffs.last
    assignments = work_day.assignments.transform_values { |ids| Array(ids).map(&:to_i) - [ nagai.id ] }
    assignments[closing.id.to_s] = [ nagai.id ]
    work_day.update!(assignments: assignments, unassigned_staff_ids: work_day.unassigned_staff_ids.map(&:to_i) - [ nagai.id ])
    get rotation_path

    assert_response :success
    assert_select "#post-card-#{closing.id} .post-card-spot-left", text: /永井さんが入っています/
    assert_select "#post-card-#{closing.id} ul.slot-list-container", count: 0
    # 「気をつけること」に、名札で数えた知らせは出さない
    assert_select ".caution-list a.caution-place[href='#post-card-#{closing.id}']", count: 0
  end

  test "特定時間の配置が無いローテーションは、小見出しを出さず今までどおり" do
    plan!
    get rotation_path

    assert_select ".spot-posts", count: 0
    assert_select ".cluster-status", text: /2カ所を順に回る/
    assert_select "#post-card-#{@gate.id} ul.slot-list-container"
    assert_select "#post-card-#{@lot.id} ul.slot-list-container"
  end

  test "ローテーションに入っていない時間だけの配置場所も、同じ文言にそろえる" do
    open_post = Post.create!(name: "閉門見回", rotation_type: "single_post", required_count: 1, need_start: "16:00", need_end: "17:00")
    open_post.post_activations.create!(active_date: Date.current)
    plan!
    get rotation_path

    assert_select "#post-card-#{open_post.id} .post-card-meta", text: "この時間の休憩中のスタッフが配置されます。"
  end
end
