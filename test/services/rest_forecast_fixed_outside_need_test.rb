require "test_helper"

# 配置の画面の休憩の見込み(RestForecast)も、時間割と同じく、交代なしの配置の人を、必要な時間の外は
# 振り分け先の班の休憩回しの人として数える(RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」)。
# 開発で: 配置a(交代あり・一日中)・配置b(交代なし 16:30〜17:00)に2人で、時間割では2人とも休憩があるのに、
# 配置の画面では配置aが「交代なし（休憩0）」、「気をつけること」に「休憩が0になります」と出ていた。
# 1コマ以内(30分)の交代なしの配置には休憩中の人が入るようになった(作り手の決め 2026-12-11。short_post_test)ので、
# ここでは1コマより長い 16:00〜17:00 の交代なしの配置で確かめる。
class RestForecastFixedOutsideNeedTest < ActiveSupport::TestCase
  def setup_site(shared:)
    @date = Date.current + 3
    Current.work_date = @date
    sites(:one).update!(start_time: "10:00", end_time: "17:00", shared_relief: shared)
    Current.site = sites(:one).reload
  end

  def place(name, type: "single_post", from: nil, to: nil, break_from: nil, break_to: nil)
    Post.create!(name:, rotation_type: type, required_count: 1, need_start: from.to_s, need_end: to.to_s,
                 break_start: break_from.to_s, break_end: break_to.to_s)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def attend(count) = (1..count).map { |i| Staff.create!(name: "見込み出勤#{i}").tap { |s| s.work_histories.create!(work_date: @date) } }

  def forecast(posts, staffs, assignments)
    RestForecast.new(Post.where(id: posts.map(&:id)).includes(:post_activations).to_a, staffs, assignments, date: @date)
  end

  [ false, true ].each do |shared|
    label = shared ? "休憩回しが全体" : "休憩回しがローテーションごと"

    test "#{label}: 交代なしの配置(16:00〜17:00)の人は、必要な時間の外は配置aの休憩回しに数え、配置aは休憩0にならない" do
      setup_site(shared:)
      a = place("配置a")
      b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
      s = attend(2)
      result = forecast([ a, b ], s, { a.id.to_s => [ s[0].id ], b.id.to_s => [ s[1].id ] })

      unit = result.for_post(a)
      assert_not unit.no_relief?, "配置aが休憩0の見込みになっている"
      # 2人で配置aを回す。配置bの人は 16:00〜17:00(7時間のうち1時間)は配置bにいるので、そのぶん休憩は半分より少し減る
      assert_equal 2, unit.people
      assert_equal 43, unit.rate
      assert result.for_post(b).fixed
      assert result.for_post(b).lent, "配置bの人は、必要な時間の外はほかの班に入る"
      assert_nil result.suggestion
    end
  end

  test "休憩の時間を決めた交代なしの配置の人は、今までどおりほかの班には数えない" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "12:00", to: "17:00", break_from: "14:00", break_to: "14:30")
    s = attend(2)
    result = forecast([ a, b ], s, { a.id.to_s => [ s[0].id ], b.id.to_s => [ s[1].id ] })

    assert result.for_post(a).no_relief?
    assert_not result.for_post(b).lent
  end

  test "一日中の交代なしの配置の人は、今までどおりほかの班には数えない" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed")
    s = attend(2)
    result = forecast([ a, b ], s, { a.id.to_s => [ s[0].id ], b.id.to_s => [ s[1].id ] })

    assert result.for_post(a).no_relief?
    assert_not result.for_post(b).lent
  end

  test "入れるほかの班が無ければ、交代なしの配置の人はほかの班に数えない(必要な時間の外は待機のまま)" do
    setup_site(shared: false)
    b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
    s = attend(1)
    result = forecast([ b ], s, { b.id.to_s => [ s[0].id ] })

    assert_not result.for_post(b).lent
  end

  test "待機の人の行き先には、交代なしの配置の人を出さない" do
    setup_site(shared: false)
    a = place("配置a")
    b = place("配置b", type: "fixed", from: "16:00", to: "17:00")
    s = attend(3)
    result = forecast([ a, b ], s, { a.id.to_s => [ s[0].id ], b.id.to_s => [ s[1].id ] })

    assert_nil result.destination_for(s[1])
    assert_equal [ s[2] ], result.standby_members_for(a).map(&:first)
    # 待機の1人と配置bの人(必要な時間の外)で配置aを回す
    assert_equal 3, result.for_post(a).people
  end
end
