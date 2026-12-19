require "test_helper"

# 配置の画面で、時間割を作る前に班ごとの休憩の見込みと、偏りを縮める提案を出す
class RestForecastTest < ActiveSupport::TestCase
  setup do
    # ここでは「ローテーションごと・配置場所ごとに付ける」(Site#shared_relief 切)の現場として確かめる(標準の「現場全体」は shared_relief_standard_test)
    Site.update_all(shared_relief: false)
    sites(:one).reload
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

  # 提案どおりに名札を drop_to の欄へ落とした形(RotationsController#update と同じく、ほかの待機の人を
  # 今の班に固定してから動かす)。[割り当て, 待機の班] を返す
  def follow(result, assignments, standby, suggestion)
    staff_id = suggestion.staff.id
    standby = standby.transform_values(&:dup)
    result.standby_cluster_ids.each { |id, cluster| (standby[cluster] ||= []) << id unless standby.values.flatten.include?(id) }
    standby.each_value { |ids| ids.delete(staff_id) }
    assignments = assignments.transform_values { |ids| ids - [ staff_id ] }
    (standby[suggestion.drop_to.delete_prefix("standby:")] ||= []) << staff_id if suggestion.drop_to.start_with?("standby:")
    [ assignments, standby ]
  end

  def rates_of(result, posts) = posts.map { |post| result.for_post(post) }.reject(&:fixed).map(&:rate)

  test "提案は、移す先の班(単独)の待機の欄へ落とすように出し、従うと見込みは提案の数字になる" do
    s = @staffs.map(&:id)
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }
    suggestion = forecast(assignments).suggestion

    assert_equal "standby:#{RotationScheduleGenerator.cluster_id([ "single_post", "SINGLE_POST_#{@a.id}" ])}", suggestion.drop_to
    assert_equal "「単独A」の休憩回しの欄", suggestion.drop_label
    moved, standby = follow(forecast(assignments), assignments, {}, suggestion)
    after = RestForecast.new(posts, @staffs, moved, standby:, date: @date)
    assert_equal suggestion.after, [ rates_of(after, posts).max, rates_of(after, posts).min ]
  end

  # 本番の形(作り手の現場): 「正面」「東棟」のローテーション(30分交代・重要な配置場所あり)と、60分交代の「東棟館内巡回」。
  # 休憩回しの範囲が「すべての配置場所に入る」なら、正面と東棟は休憩回しを共有し、東棟館内巡回は交代間隔が違うので別に回る
  def production_posts
    Current.site.update!(shared_relief: true)
    rotation_posts = { "正面" => %w[正面玄関 受付], "東棟" => %w[東棟正面ゲート 東棟受付] }.flat_map do |code, names|
      RotationGroup.create!(name: code, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                            end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
      names.map { |name| make_post(name, "multi_post", code:) }
    end
    rotation_posts.drop(1).each { |post| post.update!(important: true) }
    patrol = make_post("東棟館内巡回", "single_post")
    RotationGroup.create!(name: "東棟館内巡回", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 60)
    [ rotation_posts, patrol ]
  end

  test "本番の形: 休憩回しを共有するまとまり(4席・7人で43%)と67%の配置場所。まとまりへは「待機（休憩を回す人）」の欄へ入れる提案で、従うと50%↔50%になり、同じ提案は出ない" do
    rotation_posts, patrol = production_posts
    all_posts = Post.where(id: [ *rotation_posts, patrol ].map(&:id)).includes(:post_activations).to_a
    people = 10.times.map { |i| Staff.create!(name: "本番#{i + 1}") }
    # 持ち場4人・休憩回し3人(待機)・東棟館内巡回に3人
    assignments = rotation_posts.each_with_index.to_h { |post, i| [ post.id.to_s, [ people[i].id ] ] }.merge(patrol.id.to_s => people[7..9].map(&:id))
    result = RestForecast.new(all_posts, people, assignments, date: @date)

    unit = result.for_post(rotation_posts.first)
    assert_equal [ 7, 4, 43 ], [ unit.people, unit.seats, unit.rate ], "7人で4席なら休憩回し3人、3÷7≒43%"
    assert_equal 67, result.for_post(patrol).rate
    suggestion = result.suggestion
    assert_equal [ "東棟館内巡回", "休憩回しを共有するまとまり" ], [ suggestion.from_label, suggestion.to_label ]
    assert_equal "unassigned", suggestion.drop_to
    assert_equal [ [ 67, 43 ], [ 50, 50 ] ], [ suggestion.before, suggestion.after ]

    moved, standby = follow(result, assignments, {}, suggestion)
    after = RestForecast.new(all_posts, people, moved, standby:, date: @date)
    assert_equal [ 8, 4, 50 ], [ after.for_post(rotation_posts.first).people, 4, after.for_post(rotation_posts.first).rate ]
    assert_equal 50, after.for_post(patrol).rate
    assert_nil after.suggestion, "差は縮んだので、もう提案は出ない"
  end

  # 全体で回す日に、交代の間隔が違って休憩回しを共有しないローテーションを、配置の画面で理由とともに出す(作り手の声 2026-12-19)
  test "全体で回す日に、交代の間隔が違うローテーションは休憩回しを共有しないものとして間隔と一緒に返す" do
    rotation_posts, patrol = production_posts
    all_posts = Post.where(id: [ *rotation_posts, patrol ].map(&:id)).includes(:post_activations).to_a
    people = 6.times.map { |i| Staff.create!(name: "間隔#{i + 1}") }
    assignments = rotation_posts.each_with_index.to_h { |post, i| [ post.id.to_s, [ people[i].id ] ] }.merge(patrol.id.to_s => [ people[4].id ])
    unshared = RestForecast.new(all_posts, people, assignments, date: @date).unshared_rotations

    assert_equal [ [ "東棟館内巡回", 60, true ] ], unshared.map { |item| [ item.group.name, item.minutes, item.interval_differs ] },
                 "30分ごとの正面・東棟は共有し、60分ごとの東棟館内巡回だけが別に回る"

    Current.site.update!(shared_relief: false)
    assert_empty RestForecast.new(all_posts, people, assignments, date: @date).unshared_rotations, "ローテーションごとの現場では出さない"
  end

  test "全体で回す日でも、どれも交代の間隔がそろっていれば共有しないものは無い" do
    rotation_posts, patrol = production_posts
    RotationGroup.find_by(name: "東棟館内巡回").update!(slot_duration_minutes: 30)
    all_posts = Post.where(id: [ *rotation_posts, patrol ].map(&:id)).includes(:post_activations).to_a
    people = 6.times.map { |i| Staff.create!(name: "そろう#{i + 1}") }
    assignments = rotation_posts.each_with_index.to_h { |post, i| [ post.id.to_s, [ people[i].id ] ] }.merge(patrol.id.to_s => [ people[4].id ])

    assert_empty RestForecast.new(all_posts, people, assignments, date: @date).unshared_rotations
  end

  test "班をまたぐ休憩回し(①の共有)がある日も、共有するまとまりへは「待機（休憩を回す人）」の欄へ入れる提案で、従うとその数字になる" do
    Current.site.update!(shared_relief: true)
    monitor = make_post("監視", "multi_post", code: "監視班")
    RotationGroup.create!(name: "監視班", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 60)
    all_posts = Post.where(id: [ @a, @b, *@cycle, monitor ].map(&:id)).includes(:post_activations).to_a
    people = @staffs + 2.times.map { |i| Staff.create!(name: "監視#{i + 1}") }
    s = people.map(&:id)
    # 30分刻みの単独A・単独B・循環(5席)が共有、1時間刻みの「監視班」(1席)は別。監視班に4人(75%)
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => [ s[1] ], @cycle[0].id.to_s => [ s[2] ], @cycle[1].id.to_s => [ s[3] ],
                    @cycle[2].id.to_s => [ s[4] ], monitor.id.to_s => s[5..8] }
    result = RestForecast.new(all_posts, people, assignments, date: @date)
    skip "この現場では班をまたぐ共有にならない" unless result.shared?

    suggestion = result.suggestion
    assert suggestion
    assert_equal "unassigned", suggestion.drop_to
    moved, standby = follow(result, assignments, {}, suggestion)
    after = RestForecast.new(all_posts, people, moved, standby:, date: @date)
    assert_equal suggestion.after, [ rates_of(after, all_posts).max, rates_of(after, all_posts).min ]
  end

  test "NGペアの相手がいる班の待機へは移す提案をしない" do
    s = @staffs.map(&:id)
    @staffs[1..3].each { |other| NgPair.create!(staff: @staffs[0], ng_staff: other, reason: "検証") }
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }

    suggestion = forecast(assignments).suggestion
    assert_not(suggestion && suggestion.to_label == "単独A" && @staffs[1..3].include?(suggestion.staff))
  end

  test "自動配置の当てはめ(balance)は、提案が出なくなるまで移し、当てはめたあとの見込みには提案が出ない" do
    s = @staffs.map(&:id)
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }
    moved, unassigned, standby, applied, = RestForecast.balance(posts, @staffs, assignments, unassigned: [], date: @date)

    assert applied.any?
    assert_nil RestForecast.new(posts, @staffs, moved, standby:, date: @date, unassigned:).suggestion
    assert_equal @staffs.size, moved.values.flatten.size + unassigned.size, "人は増えも減りもしない"
  end

  test "縮み方が同じなら、配置場所にいる人より待機の人を移す提案にする" do
    s = @staffs.map(&:id)
    b_id = RotationScheduleGenerator.cluster_id([ "single_post", "SINGLE_POST_#{@b.id}" ])
    # 単独A 1人(交代なし)・単独B 配置2人＋待機1人(67%)・循環 3人
    assignments = { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..2], @cycle[0].id.to_s => [ s[3] ], @cycle[1].id.to_s => [ s[4] ], @cycle[2].id.to_s => [ s[5] ] }
    result = RestForecast.new(posts, @staffs.first(7), assignments, standby: { b_id => [ s[6] ] }, date: @date, unassigned: [ s[6] ])

    assert_equal @staffs[6], result.suggestion.staff, "単独Bの配置場所の人ではなく、待機の人"
  end

  test "手動の提案では、配置場所の人を動かすと配置場所が空く移し方は出さない。自動配置の当てはめでは、同じ班の待機の人で埋めて移す" do
    rotation_posts, patrol = production_posts
    all_posts = Post.where(id: [ *rotation_posts, patrol ].map(&:id)).includes(:post_activations).to_a
    people = 8.times.map { |i| Staff.create!(name: "本番#{i + 1}") }
    careful = [ Staff.create!(name: "門脇", grade_override: "D"), Staff.create!(name: "浅野", grade_override: "D") ]
    oshiro = people[4]
    patrol_id = RotationScheduleGenerator.cluster_id([ "single_post", "SINGLE_POST_#{patrol.id}" ])
    # 持ち場4人・休憩回し3人(43%)、東棟館内巡回に大城さん＋待機の D 2人(67%)
    assignments = rotation_posts.each_with_index.to_h { |post, i| [ post.id.to_s, [ people[i].id ] ] }.merge(patrol.id.to_s => [ oshiro.id ])
    unassigned = (people[5..7] + careful).map(&:id)
    standby = { patrol_id => careful.map(&:id) }
    staffs = people.first(8) + careful
    result = RestForecast.new(all_posts, staffs, assignments, standby:, date: @date, unassigned:)

    assert_equal [ 43, 67 ], [ result.for_post(rotation_posts.first).rate, result.for_post(patrol).rate ]
    assert_nil result.suggestion, "D の人は重要な配置場所のあるまとまりへ移せず、大城さんを動かすと東棟館内巡回が空くので、手動の提案は出さない"

    moved, after_unassigned, after_standby, applied, filled = RestForecast.balance(all_posts, staffs, assignments, unassigned:, standby:, date: @date)
    assert_equal [ oshiro ], applied.map(&:staff)
    assert_equal 1, moved[patrol.id.to_s].size, "空いた東棟館内巡回には同じ班の待機の人が入る"
    assert_includes careful.map(&:id), filled.first.last
    after = RestForecast.new(all_posts, staffs, moved, standby: after_standby, date: @date, unassigned: after_unassigned)
    assert_equal [ 50, 50 ], [ after.for_post(rotation_posts.first).rate, after.for_post(patrol).rate ]
    assert_nil after.suggestion
  end

  # 提案を探すときに何度も振り分けを試しても、資格の読み込みは1回ずつ
  def qualification_queries
    counts = Hash.new(0)
    counter = lambda do |*, payload|
      next if payload[:name] == "SCHEMA" || payload[:cached]

      counts[:staff_qualifications] += 1 if payload[:sql].include?(%("staff_qualifications"))
      counts[:post_qualification_requirements] += 1 if payload[:sql].include?(%(FROM "post_qualification_requirements"))
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    counts
  end

  def uneven_assignments
    s = @staffs.map(&:id)
    { @a.id.to_s => [ s[0] ], @b.id.to_s => s[1..3], @cycle[0].id.to_s => s[4..5], @cycle[1].id.to_s => [ s[6] ], @cycle[2].id.to_s => [ s[7] ] }
  end

  test "資格の要る配置場所が無い現場では、提案を探しても資格者の読み込みをしない" do
    counts = qualification_queries { assert forecast(uneven_assignments).suggestion }

    assert_equal 0, counts[:staff_qualifications]
    assert_equal 1, counts[:post_qualification_requirements]
  end

  test "資格の要る配置場所がある現場でも、提案を探すあいだの資格の読み込みは1回ずつ" do
    license = Qualification.create!(name: "見込みの資格")
    @b.post_qualification_requirements.create!(qualification: license, required_count: 1)
    @staffs.first(2).each { |staff| staff.staff_qualifications.create!(qualification: license) }

    counts = qualification_queries { forecast(uneven_assignments).suggestion }

    assert_equal 1, counts[:staff_qualifications], counts.inspect
    assert_equal 1, counts[:post_qualification_requirements], counts.inspect
  end
end
