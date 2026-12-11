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

  # ほかの班が受け持たない時間は、現場の終業まで時間割を作る(作り手の決め 2026-12-11 案2・案D。RotationGroup#schedule_window)
  test "前の日から使っている現場で配置Aの班の終業が16:30でも、［配置から時間割まで作る］で配置Cに休憩の人が入り、2人とも17:00まで時間割にいる" do
    RotationGroup.for_post!(@a).update!(end_time: "16:30")
    post daily_plan_rotation_path, params: { policy: "standard" }

    slots = ScheduleSlot.where(work_date: Date.current).to_a
    late = slots.select { |slot| slot.duty? && slot.post_id == @c.id }
    assert_equal [ ShiftClock.minutes("16:30") ], late.map(&:start_minute).uniq
    assert_equal 2, slots.select { |slot| slot.end_minute == ShiftClock.minutes("17:00") }.map(&:staff_id).uniq.size, "2人とも17:00まで"
    get rotation_path
    assert_select "#post-card-#{@c.id} .post-card-meta", text: /短い配置なので/
    assert_select ".caution-list li", text: /休憩中の人がいないため空いています/, count: 0
  end

  # 本番で(2026-12-11 の3回目): 更新前の配置の名札が短い配置Bに残ったまま［この配置で時間割を再作成する］を押すと、
  # 配置Aのカードが「交代なし（休憩0）」になり、配置Aの班の終業が16:30だと配置Cが空き、時間割も16:30までだった
  test "時間の編集: 現場の始業・終業より短くしたとき、ほかのローテーションが動いていなければ現場の終業まで時間割に入ると出す" do
    get edit_rotation_group_path(RotationGroup.for_post!(@a))
    assert_select ".form-help", text: /現場の始業・終業（10:00〜17:00）より短くしたとき、その前後の時間にほかのローテーションが動いていなければ/
  end

  test "短い配置に名札が残っていても、その人は休憩回しに数え、配置Aの班の終業が16:30でも配置Cに入り、時間割は17:00まである" do
    RotationGroup.for_post!(@a).update!(end_time: "16:30")
    post daily_plan_rotation_path, params: { policy: "standard" }
    tsunashima, matsuba = Staff.order(:id).last(2)
    WorkDay.for(Date.current).update!(assignments: { @a.id.to_s => [ tsunashima.id ], @b.id.to_s => [ matsuba.id ], @c.id.to_s => [] })
    post generate_by_code_rotation_groups_path

    slots = ScheduleSlot.where(work_date: Date.current).to_a
    assert_equal [ ShiftClock.minutes("16:30") ], slots.select { |slot| slot.duty? && slot.post_id == @c.id }.map(&:start_minute)
    assert_equal ShiftClock.minutes("17:00"), slots.map(&:end_minute).max
    get rotation_path
    assert_select "#post-card-#{@a.id} .rest-forecast-none", count: 0
    assert_select ".caution-list li", text: /休憩が0になります/, count: 0
  end

  test "短い配置Bに名札が残っていても、その人は配置Aの休憩回しに数え、休憩の見込みを休憩0にしない" do
    post daily_plan_rotation_path, params: { policy: "standard" }
    tsunashima, matsuba = Staff.order(:id).last(2)
    WorkDay.for(Date.current).update!(assignments: { @a.id.to_s => [ tsunashima.id ], @b.id.to_s => [ matsuba.id ], @c.id.to_s => [] })
    get rotation_path
    assert_select "#post-card-#{@a.id} .rest-forecast-none", count: 0
    assert_select "#post-card-#{@a.id} .rest-forecast", text: /2人・必要人数1人/
  end

  test "配置場所の編集: 短い配置なら、配置タイプが効かないことを出す。長い配置では隠しておく" do
    get edit_post_path(@c)
    assert_select ".short-post-note:not([hidden])", text: /30分（1コマ）以内の短い配置なので/
    get edit_post_path(@a)
    assert_select ".short-post-note[hidden]"
  end
end
