require "test_helper"

# 自動配置画面で、時間割を作る前に班ごとの休憩の見込みと、偏りを縮める提案を出す
class RestForecastTest < ActiveSupport::TestCase
  setup do
    @date = Date.current
    @a = make_post("単独A", "single_post")
    @b = make_post("単独B", "single_post")
    @cycle = %w[循環1 循環2 循環3].map { |name| make_post(name, "multi_post", code: "循環") }
    @staffs = 8.times.map { |i| Staff.create!(name: "見込み#{i + 1}") }
  end

  def make_post(name, type, code: nil) = Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: 1)

  def posts = Post.where(id: [ @a, @b, *@cycle ].map(&:id)).includes(:post_activations).to_a

  def forecast(assignments, staffs = @staffs) = RestForecast.new(posts, staffs, assignments, date: @date)

  test "単独A(1人)・単独B(2人)・循環3ポスト(5人)の休憩の見込みは 0%・50%・40%" do
    s = @staffs.map(&:id)
    result = forecast({ @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..2], @cycle[0].id.to_s => s[3..4], @cycle[1].id.to_s => s[5..6], @cycle[2].id.to_s => [ s[7] ] })

    assert_equal 0, result.for_post(@a).rate
    assert result.for_post(@a).no_relief?
    assert_equal 50, result.for_post(@b).rate
    assert_equal 40, result.for_post(@cycle.first).rate
    assert_equal "循環", result.for_post(@cycle.last).label
  end

  test "固定配置は割合を出さず、固定として扱う" do
    monitor = make_post("モニター室", "fixed")
    result = RestForecast.new(posts + [ monitor ], @staffs, { monitor.id.to_s => [ @staffs.first.id ] }, date: @date)

    assert result.for_post(monitor).fixed
  end

  test "待機の人がいれば時間割を作るときに休憩の少ない班へ回るので、見込みにも入る" do
    s = @staffs.map(&:id)
    # 7人を割り当て済み(単独Aは1人)、待機が1人
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..2], @cycle[0].id.to_s => s[3..4], @cycle[1].id.to_s => [ s[5] ], @cycle[2].id.to_s => [ s[6] ] }
    result = forecast(assignments)

    assert_equal 50, result.for_post(@a).rate, "待機の人は単独Aに回る"
  end

  test "1人で交代の無い班があり、ほかの班から1人移せば差が縮まるときは、その提案を出す" do
    s = @staffs.map(&:id)
    # 単独A 1人(0%)・単独B 3人(67%)・循環 4人(25%)
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }
    result = forecast(assignments)

    suggestion = result.suggestion
    assert suggestion, "提案が出る"
    assert_equal [ "単独B", "単独A" ], [ suggestion.from_label, suggestion.to_label ]
    assert_equal [ 67, 0 ], suggestion.before
    assert_equal [ 50, 25 ], suggestion.after
  end

  test "移しても差が縮まらないときは提案しない" do
    s = @staffs.map(&:id)
    # 単独Aと単独Bに2人ずつ、循環に4人 → 50%・50%・25%。どう1人動かしても 5ポイント以上は縮まらない
    assignments = { @a.id.to_s => s[0..1], @b.id.to_s => s[2..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }
    result = forecast(assignments)

    assert_equal [ 50, 50, 25 ], [ @a, @b, @cycle.first ].map { |post| result.for_post(post).rate }
    assert_nil result.suggestion
  end

  test "待機メンバーを手で1つの班に寄せて偏ったときは、別の班の待機メンバーへ移す提案を出す" do
    s = @staffs.map(&:id)
    a_id = RotationScheduleGenerator.cluster_id([ "single_post", "SINGLE_POST_#{@a.id}" ])
    b_id = RotationScheduleGenerator.cluster_id([ "single_post", "SINGLE_POST_#{@b.id}" ])
    # 単独A 1人・単独B 1人・循環 3人が割り当て済み、待機3人を全部単独Bへ寄せた
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => [ s[1] ], @cycle[0].id.to_s => [ s[2] ], @cycle[1].id.to_s => [ s[3] ], @cycle[2].id.to_s => [ s[4] ] }
    result = RestForecast.new(posts, @staffs, assignments, standby: { b_id => s[5..7] }, date: @date)

    assert_equal 75, result.for_post(@b).rate
    assert_equal({ s[5] => b_id, s[6] => b_id, s[7] => b_id }, result.standby_cluster_ids)
    suggestion = result.suggestion
    assert suggestion
    assert_equal "単独B", suggestion.from_label
    assert_not_equal "単独B", suggestion.to_label
    assert a_id
  end

  test "D(要注意人物)の人を、重要な配置場所のある班へ移す提案はしない" do
    s = @staffs.map(&:id)
    @a.update!(important: true)
    @staffs[1].update!(grade_override: "D")
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }

    suggestion = forecast(assignments).suggestion
    assert suggestion
    assert_equal "単独A", suggestion.to_label
    assert_equal @staffs[2], suggestion.staff, "D の見込み2さんではなく、次の人を移す"
  end

  test "A以上の人を移すと「A以上◯人」が足りなくなる提案はしない" do
    s = @staffs.map(&:id)
    @b.update!(min_a_count: 1)
    @staffs[1].update!(grade_override: "A")
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }

    suggestion = forecast(assignments).suggestion
    assert suggestion
    assert_equal @staffs[2], suggestion.staff, "単独Bのただ1人の A(見込み2さん)は動かさない"
  end
end
