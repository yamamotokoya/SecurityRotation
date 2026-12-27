require "test_helper"

# 休憩回しの標準「現場全体で休憩をそろえる」(Site#shared_relief 入。ROADMAP 2-16 の1)。
# 余った人は休憩回しとして、コマの刻みがそろうローテーション・交代ありの配置の休憩に入る。
# 交代ありの配置に専属の休憩回しは付けない
class SharedReliefStandardTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 7
    Current.work_date = @day
  end

  def rotation(name, minutes: 30, start: "08:00", finish: "17:00")
    RotationGroup.create!(name:, rotation_type: "multi_post", start_time: Time.zone.parse(start),
                          end_time: Time.zone.parse(finish), slot_duration_minutes: minutes)
  end

  # 交代ありの配置の時間を決めておく(決めなければ 8:00〜17:00 の30分交代)
  def solo_hours(post, minutes:, start: "08:00", finish: "17:00")
    RotationGroup.for_post!(post).update!(start_time: Time.zone.parse(start), end_time: Time.zone.parse(finish), slot_duration_minutes: minutes)
  end

  def post(name, type: "multi_post", code: nil, **attrs)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, base_post: true, **attrs)
  end

  def attend(name, **attrs)
    Staff.create!(name:, staff_type: "アルバイト", **attrs).tap { |staff| staff.work_histories.create!(work_date: @day) }
  end

  def slots = ScheduleSlot.where(work_date: @day)

  def rests_of(staffs) = staffs.to_h { |staff| [ staff.name, slots.where(staff:, slot_type: %w[rest standby]).count ] }

  def assert_no_double_booking
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  # 5カ所のローテーション＋交代ありの配置1カ所・出勤7人(作り手の現場で起きたこと)
  def five_and_one
    rotation("東エリア")
    @cycle = %w[東1 東2 東3 東4 東5].map { |name| post(name, code: "東エリア") }
    @solo = post("北口", type: "single_post")
    @staffs = %w[佐藤 鈴木 高橋 田中 伊藤 渡辺 山本].map { |name| attend(name) }
  end

  test "新しい現場の休憩回しは、標準で「すべての配置場所に入る」" do
    assert Site.new.shared_relief?
  end

  test "5カ所のローテーション＋交代ありの配置・7人で［配置から時間割まで作る］と、7人とも休憩があり、差はコマ1つ以内" do
    five_and_one
    result = DailyPlanBuilder.new(date: @day).call
    assert_equal :created, result.status

    rests = rests_of(@staffs)
    assert rests.values.all?(&:positive?), "休めない人がいない: #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, 1, "7人の休憩がそろう: #{rests}"
    # 交代ありの配置には専属の休憩回しを付けない(北口の持ち場の人1人だけ。休む間は休憩回しが入る)
    record = SharedReliefScheduler.shared_records(Current.site.id, @day).sole
    solo_group = RotationGroup.find_by!(name: "北口")
    assert_equal 1, record["regulars"][solo_group.id.to_s].size
    assert_equal 1, record["reliever_ids"].size
    # どのコマも6カ所に1人ずつ入る
    slots.where(slot_type: :duty).group_by(&:start_time).each do |time, list|
      assert_equal (@cycle + [ @solo ]).map(&:id).sort, list.map(&:post_id).sort, "#{time.strftime('%H:%M')} の配置場所が埋まる"
    end
    assert_no_double_booking

    # 休憩の合計(RestSummary)も同じ数え方: いちばん少ない人と多い人の差は1コマ(30分)以内
    extremes = RestSummary.new(@day).extremes
    assert_operator extremes.most_minutes - extremes.least_minutes, :<=, 30
  end

  test "配置の画面の休憩の見込みは、休憩回しを共有する1つのまとまりで出て、偏りの提案は出ない" do
    five_and_one
    DailyPlanBuilder.new(date: @day).allocate
    work_day = WorkDay.for(@day)
    forecast = RestForecast.new(Post.active_on(@day), Staff.attending_on(@day), work_day.assignments,
                                standby: work_day.standby_groups, date: @day, unassigned: work_day.unassigned_staff_ids)

    unit = forecast.for_post(@solo)
    assert_same unit, forecast.for_post(@cycle.first), "ローテーションと交代ありの配置で1つの見込み"
    assert_equal [ 7, 6 ], [ unit.people, unit.seats ]
    assert_nil forecast.suggestion
  end

  test "「ローテーションごと・配置場所ごとに付ける」を選んだ現場は、今までどおり余った人をローテーションか交代ありの配置に配り、その中だけで回す" do
    Current.site.update!(shared_relief: false)
    five_and_one
    DailyPlanBuilder.new(date: @day).call

    assert_empty SharedReliefScheduler.shared_records(Current.site.id, @day)
    slots.group_by(&:staff_id).each_value { |list| assert_equal 1, list.map(&:rotation_group_id).uniq.size, "1人は1つの中だけ" }
    assert_equal 7, slots.distinct.count(:staff_id)
  end

  test "コマの長さが違うローテーションどうしは休憩回しを共有せず、まとまりごとに人数に合わせて休憩回しを付ける" do
    rotation("30分の所", minutes: 30)
    rotation("60分の所", minutes: 60)
    thirty = %w[A1 A2 A3].map { |name| post(name, code: "30分の所") }
    sixty = %w[B1 B2].map { |name| post(name, code: "60分の所") }
    x = post("交代ありX", type: "single_post")
    y = post("交代ありY", type: "single_post")
    solo_hours(x, minutes: 30)
    solo_hours(y, minutes: 60)
    staffs = 10.times.map { |i| attend("出勤#{i + 1}") }

    DailyPlanBuilder.new(date: @day).call

    records = SharedReliefScheduler.shared_records(Current.site.id, @day)
    groups = ->(names) { RotationGroup.where(name: names).ids.sort }
    by_groups = records.to_h { |record| [ record["group_ids"].sort, record["reliever_ids"].size ] }
    # 必要人数 4(30分)と 3(60分)に、余った3人を「人数 ÷ 必要人数」の小さい所へ足す → 2人と1人
    assert_equal({ groups.([ "30分の所", "交代ありX" ]) => 2, groups.([ "60分の所", "交代ありY" ]) => 1 }, by_groups)

    # 1人は1つのまとまりの中だけで動き、まとまりの中の休憩はそろう
    bundles = records.map { |record| record["group_ids"] }
    staffs.each do |staff|
      group_ids = slots.where(staff:).distinct.pluck(:rotation_group_id)
      assert bundles.one? { |ids| (group_ids - ids).empty? }, "#{staff.name}は1つのまとまりの中だけ"
    end
    [ thirty + [ x ], sixty + [ y ] ].each do |posts|
      people = staffs.select { |staff| slots.where(staff:, post: posts).exists? }
      rests = rests_of(people)
      assert rests.values.all?(&:positive?), "休めない人がいない: #{rests}"
      assert_operator rests.values.max - rests.values.min, :<=, 1, "まとまりの中の休憩がそろう: #{rests}"
    end
    assert_no_double_booking

    forecast = RestForecast.new(Post.active_on(@day), Staff.attending_on(@day), WorkDay.for(@day).assignments, date: @day)
    assert_not_same forecast.for_post(x), forecast.for_post(y), "見込みもまとまりごと"
    assert_equal [ 6, 4 ], [ forecast.for_post(x).people, forecast.for_post(x).seats ]
    assert_equal [ 4, 3 ], [ forecast.for_post(y).people, forecast.for_post(y).seats ]
  end

  test "共有した1カ所の交代間隔を変えて作り直すと、まとまりが分かれ、休憩回しの人を振り分け直して二重配置にならない" do
    five_and_one
    DailyPlanBuilder.new(date: @day).call
    solo_group = RotationGroup.find_by!(name: "北口")
    solo_group.update!(slot_duration_minutes: 60)

    assert RotationScheduleGenerator.new(solo_group, date: @day).call

    assert_empty SharedReliefScheduler.shared_records(Current.site.id, @day), "共有する相手がいなくなった"
    assert_equal @staffs.size, slots.distinct.count(:staff_id), "全員がどこかの時間割に入っている"
    slots.group_by(&:staff_id).each do |staff_id, list|
      list.sort_by(&:start_time).each_cons(2) do |earlier, later|
        assert_operator earlier.end_time, :<=, later.start_time, "スタッフ#{staff_id}の時間が重ならない"
      end
    end
  end

  test "資格・NGペア・必要な時間・交代なしの配置があっても、決まりを守って現場全体で休憩を回す" do
    license = Qualification.create!(name: "標準の検証の資格")
    rotation("正門エリア")
    gate, east, west = %w[正門 東門 西門].map { |name| post(name, code: "正門エリア") }
    gate.post_qualification_requirements.create!(qualification: license, required_count: 1)
    solo = post("搬入口", type: "single_post")
    monitor = post("モニター室", type: "fixed")
    staffs = 8.times.map { |i| attend("検証#{i + 1}") }
    staffs.first(3).each { |staff| staff.staff_qualifications.create!(qualification: license) }
    NgPair.create!(staff: staffs[4], ng_staff: staffs[5], reason: "検証")

    DailyPlanBuilder.new(date: @day).call
    monitor_group = RotationGroup.find_by!(name: "モニター室")
    record = SharedReliefScheduler.shared_records(Current.site.id, @day).sole
    assert_not_includes record["group_ids"], monitor_group.id, "交代なしの配置は共有しない"
    assert_empty monitor_group.slots_on(@day).where(slot_type: %w[rest standby]), "交代なしの配置には休憩を自動で入れない"

    # 搬入口は 9:00 から要る(必要な時間)。作り直すと、8:00 台は搬入口に人を入れない
    solo.update!(need_start: "09:00", need_end: "17:00")
    solo_group = RotationGroup.find_by!(name: "搬入口")
    assert RotationScheduleGenerator.new(solo_group, date: @day).call

    solo_minutes = slots.where(post: solo, slot_type: :duty).map(&:start_minute)
    assert solo_minutes.any? && solo_minutes.min == 9 * 60, "必要な時間(9:00)の前は搬入口に人を入れず、9:00 からは入る: #{solo_minutes.min}"
    holder_ids = staffs.first(3).map(&:id)
    slots.where(slot_type: :duty).group_by(&:start_time).each do |time, list|
      label = time.strftime("%H:%M")
      assert list.any? { |slot| slot.post_id == gate.id && holder_ids.include?(slot.staff_id) }, "#{label} の正門に資格者"
      list.group_by(&:post_id).each_value do |same|
        assert_not (same.map(&:staff_id) & [ staffs[4].id, staffs[5].id ]).size == 2, "#{label} NGペアが同じ配置場所にいない"
      end
      needed = [ gate, east, west, solo ].select { |p| p.reload.needed_between?(ShiftClock.minutes(time), ShiftClock.minutes(time) + 30) }
      assert_equal needed.map(&:id).sort, list.map(&:post_id).reject { |id| id == monitor.id }.sort, "#{label} の配置場所が埋まる"
    end
    assert_no_double_booking
    people = staffs.reject { |staff| monitor_group.slots_on(@day).exists?(staff:) }
    rests = rests_of(people)
    assert rests.values.all?(&:positive?), "交代なしの配置の人のほかは全員休める: #{rests}"
  end

  test "2人以上の配置場所を回るローテーションでも、NGペアの2人を同じ時間に同じ配置場所へ入れない" do
    rotation("正門エリア")
    post("正門", code: "正門エリア", required_count: 2)
    %w[東門 案内所].each { |name| post(name, code: "正門エリア") }
    rotation("駐車場")
    %w[入口 出口].each { |name| post(name, code: "駐車場") }
    staffs = 9.times.map { |i| attend("組#{i + 1}") }

    # どの2人を NGペアにしても一緒にならない(持ち場の人どうし・持ち場の人と休憩回しの人・休憩回しの人どうし)
    staffs.combination(2) do |a, b|
      NgPair.delete_all
      NgPair.create!(staff: a, ng_staff: b)
      DailyPlanBuilder.new(date: @day).call

      together = slots.where(slot_type: :duty, staff: [ a, b ]).group_by { |slot| [ slot.start_time, slot.post_id ] }.select { |_, list| list.size > 1 }
      assert_empty together.keys, "#{a.name}と#{b.name}が同じ時間に同じ配置場所にいない"
      assert_equal [ 6 ], slots.where(slot_type: :duty).group(:start_time).count.values.uniq, "どのコマも配置場所が埋まる"
      rests = rests_of(staffs)
      assert_operator rests.values.max - rests.values.min, :<=, 1, "休憩の差はコマ1つ以内: #{rests}"
      assert_no_double_booking
    end
  end

  test "休憩回しに評価 D の人がいても、重要な配置場所を含むローテーションの席には入れない" do
    rotation("正門エリア")
    %w[正門 東門].each { |name| post(name, code: "正門エリア", important: true) }
    rotation("駐車場", minutes: 30)
    %w[入口 出口].map { |name| post(name, code: "駐車場") }
    post("搬入口", type: "single_post")
    staffs = 6.times.map { |i| attend("回し#{i + 1}") }
    careful = attend("要注意", grade_override: "D")

    DailyPlanBuilder.new(date: @day).call

    guarded = Post.where(rotation_group_code: "正門エリア").ids
    assert slots.where(staff: careful, post_id: guarded).none?, "D の人は重要な配置場所を含むローテーションに入らない"
    rests = rests_of(staffs + [ careful ])
    assert rests.values.all?(&:positive?), "全員休める: #{rests}"
    assert_no_double_booking
  end

  test "始業がずれても交代間隔が同じなら共有し、重なっている間だけ休憩回しが入る(8:00 始まりの交代ありの配置と 8:30 始まりのローテーション)" do
    rotation("西園", start: "08:30")
    cycle = %w[西1 西2 西3 西4 西5].map { |name| post(name, code: "西園") }
    office = post("西園本部", type: "single_post")
    staffs = %w[佐藤 鈴木 高橋 田中 伊藤 渡辺 山本].map { |name| attend(name) }

    assert_equal :created, DailyPlanBuilder.new(date: @day).call.status

    groups = RotationGroup.where(name: %w[西園 西園本部]).to_a
    record = SharedReliefScheduler.shared_records(Current.site.id, @day).sole
    assert_equal groups.map(&:id).sort, record["group_ids"].sort, "始業がずれていても共有する"
    assert_empty SharedReliefScheduler.unshared_groups(groups, @day), "共有できないの知らせは出ない"

    by_time = slots.includes(:post).group_by { |slot| slot.start_time.strftime("%H:%M") }
    first = by_time.fetch("08:00")
    assert_equal [ [ office.id, "duty" ] ], first.map { |slot| [ slot.post_id, slot.slot_type ] }, "8:00〜8:30 は西園本部の人だけが働く"
    by_time.except("08:00").each do |time, list|
      assert_equal (cycle + [ office ]).map(&:id).sort, list.select(&:duty?).map(&:post_id).sort, "#{time} の配置場所が埋まる"
      assert_equal 1, list.count { |slot| !slot.duty? }, "#{time} は1人が休む"
    end
    rests = rests_of(staffs)
    assert rests.values.all?(&:positive?), "7人とも休める: #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, 1, "7人の休憩がそろう: #{rests}"
    assert_no_double_booking

    forecast = RestForecast.new(Post.active_on(@day), Staff.attending_on(@day), WorkDay.for(@day).assignments, date: @day)
    assert_same forecast.for_post(office), forecast.for_post(cycle.first), "見込みも1つのまとまり"
  end

  test "交代間隔が同じでもコマの区切りがずれる(8:00 始まりと 8:15 始まりの30分交代)ときは共有せず、知らせる" do
    rotation("東園", start: "08:15")
    %w[東1 東2 東3].each { |name| post(name, code: "東園") }
    post("東園本部", type: "single_post")
    6.times { |i| attend("区切り#{i + 1}") }

    DailyPlanBuilder.new(date: @day).call

    assert_empty SharedReliefScheduler.shared_records(Current.site.id, @day)
    groups = RotationGroup.where(name: %w[東園 東園本部]).to_a
    assert_equal groups.map(&:id).sort, SharedReliefScheduler.unshared_groups(groups, @day).map(&:id).sort
    slots.group_by(&:staff_id).each_value { |list| assert_equal 1, list.map(&:rotation_group_id).uniq.size, "1人は1つの中だけ" }
  end

  test "夜勤でも、始業のずれる交代ありの配置と共有し、日をまたいで休憩がそろう。昼のローテーションとは共有しない" do
    rotation("夜間巡回", minutes: 60, start: "22:00", finish: "06:00")
    night_cycle = %w[夜1 夜2 夜3].map { |name| post(name, code: "夜間巡回") }
    gate = post("夜間通用口", type: "single_post")
    solo_hours(gate, minutes: 60, start: "21:00", finish: "06:00")
    rotation("昼巡回", minutes: 60, start: "08:00", finish: "17:00")
    %w[昼1 昼2].each { |name| post(name, code: "昼巡回") }
    staffs = 8.times.map { |i| attend("夜勤#{i + 1}") }

    DailyPlanBuilder.new(date: @day).call

    night_ids = RotationGroup.where(name: %w[夜間巡回 夜間通用口]).ids.sort
    record = SharedReliefScheduler.shared_records(Current.site.id, @day).sole
    assert_equal night_ids, record["group_ids"].sort, "夜勤の2つで共有し、昼のローテーションは入らない"
    night_slots = slots.where(rotation_group_id: night_ids)
    first = night_slots.select { |slot| slot.start_minute == 21 * 60 }
    assert_equal [ [ gate.id, "duty" ] ], first.map { |slot| [ slot.post_id, slot.slot_type ] }, "21:00〜22:00 は夜間通用口の人だけ"
    night_slots.select { |slot| slot.start_minute >= 22 * 60 }.group_by(&:start_minute).each do |minute, list|
      assert_equal (night_cycle + [ gate ]).map(&:id).sort, list.select(&:duty?).map(&:post_id).sort, "#{ShiftClock.label(minute)} が埋まる"
    end
    people = staffs.select { |staff| night_slots.any? { |slot| slot.staff_id == staff.id } }
    rests = rests_of(people)
    assert rests.values.all?(&:positive?), "夜勤の全員が休める: #{rests}"
    assert_operator rests.values.max - rests.values.min, :<=, 1, "夜勤の休憩がそろう: #{rests}"
    assert_no_double_booking
  end

  # ---- 配置場所ごとの「どのローテーションの休憩回しが入るか」は見ない(2026-11-26 に外した) ----
  test "前に配置場所ごとに選んだローテーションが残っていても、休憩回しは現場全体でそろう" do
    west = rotation("西園")
    east = rotation("東園")
    office = post("西園本部", type: "single_post")
    office.update_column(:relief_rotation_group_id, west.id)
    office_group = RotationGroup.for_post!(office)

    bundles = SharedReliefScheduler.shared_bundles([ west, east, office_group ], @day)
    assert_equal [ [ west, east, office_group ].map(&:id).sort ], bundles.map { |bundle| bundle.map(&:id).sort },
                 "西園本部も東園も、1つのまとまりで休憩回しを共有する"
  end

  test "「ローテーションごと・配置場所ごとに付ける」の現場では、前に選んだローテーションがあっても共有しない" do
    Current.site.update!(shared_relief: false)
    west = rotation("西園")
    office = post("西園本部", type: "single_post")
    office.update_column(:relief_rotation_group_id, west.id)

    assert_empty SharedReliefScheduler.shared_bundles([ west, RotationGroup.for_post!(office) ], @day)
  end
end
