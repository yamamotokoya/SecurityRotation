require "test_helper"

# 当日の朝に足した人は、来た時刻から後だけ組み直す(ROADMAP 2-14 の3・案A。RotationScheduleGenerator の先頭)。
# 前の日に作って配った時間割が、朝に1人足しただけで朝から全部変わらないように
class LateArrivalTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2026, 11, 25, 9, 40)
    @date = Date.current
    Current.work_date = @date
  end

  TEN = 10 * 60

  def active_post(name, code, type: "multi_post")
    Post.create!(name:, required_count: 1, rotation_type: type, rotation_group_code: code).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def staff(name)
    Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) }
  end

  def slots = ScheduleSlot.where(work_date: @date).includes(:post).to_a
  def table = slots.map { |s| [ s.rotation_group_id, s.staff_id, s.start_minute, s.slot_type, s.post_id ] }.sort
  def before_ten(rows) = rows.select { |row| row[2] < TEN }
  def at(minute, staff) = slots.find { |s| s.start_minute == minute && s.staff_id == staff.id }

  def assert_no_double_booking
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_minute ] }.select { |_, list| list.size > 1 }
    assert_empty double, "同じ人が同じ時間に二重に入らない"
  end

  # 入口・受付の2カ所を3人で回すローテーション(班の中だけで回す)
  def setup_rotate
    @a = active_post("入口", "朝班")
    @b = active_post("受付", "朝班")
    @people = %w[佐藤 鈴木 高橋].map { |name| staff(name) }
    result = StaffAllocator.new(posts: [ @a, @b ], staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    @group = RotationGroup.find_by!(name: "朝班")
  end

  def add_late!(name, from_minute)
    newcomer = staff(name)
    # 時間割の画面で足すときと同じく、来た時刻をメンバーの行に残す(RotationGroupStaff の先頭)
    @group.add_staff_on!(@date, newcomer, arrival_minute: from_minute)
    assert RotationScheduleGenerator.new(@group, date: @date, from_minute:).call
    newcomer
  end

  test "来た時刻は、今の時刻をコマの区切りに切り上げたもの(9:40 なら 10:00)" do
    setup_rotate
    assert_equal TEN, RotationScheduleGenerator.arrival_minute(@group, @date)
  end

  test "責任者が選んだ時刻があれば、その時刻から(区切りでなければ切り上げる)" do
    setup_rotate
    assert_equal 11 * 60, RotationScheduleGenerator.arrival_minute(@group, @date, at: "11:00")
    assert_equal 11 * 60 + 30, RotationScheduleGenerator.arrival_minute(@group, @date, at: "11:10")
    travel_to Time.zone.local(2026, 11, 25, 6, 0)
    assert_equal 9 * 60, RotationScheduleGenerator.arrival_minute(@group, @date, at: "09:00"), "始業前でも、来る時刻を選べばその時刻から"
  end

  test "まだ始まっていない日(明日の分・始業前)で時刻を選ばないか、1コマ目の始まりを選んだら、1日分を作り直す(nil)" do
    setup_rotate
    assert_nil RotationScheduleGenerator.arrival_minute(@group, @date + 1), "明日の分"
    assert_nil RotationScheduleGenerator.arrival_minute(@group, @date + 1, at: "08:00"), "明日の分で1コマ目の始まりを選んだ"
    assert_equal 9 * 60, RotationScheduleGenerator.arrival_minute(@group, @date + 1, at: "09:00"), "明日の分でも、来る時刻を選べばその時刻から"
    travel_to Time.zone.local(2026, 11, 25, 7, 50)
    assert_nil RotationScheduleGenerator.arrival_minute(@group, @date), "始業前"
  end

  test "時間割が始まっていれば、今より前の時刻を選んでも、今の次の交代から(済んだコマは変えない)" do
    setup_rotate
    assert_equal TEN, RotationScheduleGenerator.arrival_minute(@group, @date, at: "08:00")
    assert_equal TEN, RotationScheduleGenerator.arrival_minute(@group, @date, at: "09:00")
    assert_equal 11 * 60, RotationScheduleGenerator.arrival_minute(@group, @date, at: "11:00"), "今より後の時刻はその時刻から"
  end

  test "時間割の外の時刻を選んだら、足さずに「○:○○〜○:○○ の間で」と案内する" do
    setup_rotate
    %w[23:00 07:30 16:40 25:00 あさ].each do |text|
      arrival = RotationScheduleGenerator.arrival(@group, @date, at: text)
      assert_nil arrival.minute, text
      assert_equal "来る時刻は 08:00〜16:30 の間で選んでください。", arrival.error, text
    end
  end

  test "夜勤(22:00〜翌6:00)で 21:00 を選んだら案内し、2:00 は翌2:00 として受け付ける" do
    night = active_post("夜の入口", "夜班")
    active_post("夜の受付", "夜班")
    RotationGroup.create!(name: "夜班", rotation_type: "multi_post", start_time: Time.zone.parse("22:00"),
                          end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    %w[夜1 夜2 夜3].each { |name| staff(name) }
    result = StaffAllocator.new(posts: Post.where(rotation_group_code: "夜班").to_a, staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    group = RotationGroup.find_by!(name: "夜班")
    assert night

    assert_equal "来る時刻は 22:00〜翌05:00 の間で選んでください。", RotationScheduleGenerator.arrival(group, @date, at: "21:00").error
    assert_equal 26 * 60, RotationScheduleGenerator.arrival_minute(group, @date, at: "02:00")
  end

  test "最後のコマが始まったあとは、足さずに案内する(時刻を選んでも同じ)" do
    setup_rotate
    travel_to Time.zone.local(2026, 11, 25, 16, 50)
    [ nil, "16:30" ].each do |at|
      arrival = RotationScheduleGenerator.arrival(@group, @date, at:)
      assert_nil arrival.minute
      assert_equal "最後のコマが始まっているため、この日の時間割には入れられません。", arrival.error
    end
  end

  test "来た時刻より前のコマは1マスも変わらず、足した人は来た時刻から後のコマに入る" do
    setup_rotate
    before = table
    newcomer = add_late!("朝の追加", TEN)

    assert_equal before_ten(before), before_ten(table), "10:00 より前は1マスも変わらない"
    mine = slots.select { |s| s.staff_id == newcomer.id }
    assert mine.all? { |s| s.start_minute >= TEN }, "足した人は来た時刻より前には入らない"
    assert_equal 14, mine.size, "10:00〜17:00 の全部のコマに入る"
    assert at(TEN, newcomer).duty?, "来てすぐ配置につく"
    assert_includes @group.staffs_on(@date), newcomer
    slots.select { |s| s.start_minute >= TEN }.group_by(&:start_minute).each do |minute, list|
      [ @a, @b ].each { |post| assert_equal 1, list.count { |s| s.duty? && s.post_id == post.id }, "#{ShiftClock.label(minute)} の「#{post.name}」は1人" }
    end
    assert_no_double_booking
  end

  test "前からいた人は、ローテーション順の続きから回り、足した人は先頭の配置場所から入る" do
    setup_rotate
    on_a = @people.find { |person| at(TEN - 30, person).duty? && at(TEN - 30, person).post_id == @a.id }
    on_b = @people.find { |person| at(TEN - 30, person).duty? && at(TEN - 30, person).post_id == @b.id }
    newcomer = add_late!("朝の追加", TEN)

    assert_equal @b.id, at(TEN, on_a).post_id, "9:30 に入口にいた人は、10:00 に受付へ(ローテーション順の続き)"
    assert at(TEN, on_b).rest?, "9:30 に受付にいた人は、10:00 に休憩へ"
    assert_equal @a.id, at(TEN, newcomer).post_id, "足した人は先頭の配置場所(入口)から入る"
  end

  test "足したあとは休憩の枠が1つ増え、前からいた人の休憩も増える" do
    setup_rotate
    rests = ->(person) { slots.count { |s| s.staff_id == person.id && !s.duty? } }
    before = @people.to_h { |person| [ person.id, rests.(person) ] }
    newcomer = add_late!("朝の追加", TEN)

    assert_operator rests.(newcomer), :>, 0, "足した人も休憩がある"
    assert_operator @people.sum { |person| rests.(person) }, :>, before.values.sum, "前からいた人の休憩が増える"
  end

  test "明日の分(来た時刻が無い)は、今までどおり1日分を作り直し、足した人も朝から入る" do
    setup_rotate
    newcomer = add_late!("明日の追加", RotationScheduleGenerator.arrival_minute(@group, @date + 1))
    assert at(8 * 60, newcomer), "1コマ目から入る"
  end

  test "固定配置: 前からいた人は同じ配置場所のまま、空いている配置場所があれば足した人が入る" do
    gate = Post.create!(name: "正門", required_count: 2, rotation_type: "fixed").tap { |p| p.post_activations.create!(active_date: @date) }
    holder = staff("固定の人")
    result = StaffAllocator.new(posts: [ gate ], staffs: [ holder ], date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    @group = RotationGroup.for_post!(gate)
    before = table
    newcomer = add_late!("固定の追加", TEN)

    assert_equal before_ten(before), before_ten(table)
    assert at(TEN, holder).duty?
    assert at(TEN, newcomer).duty?
    assert_nil at(TEN - 30, newcomer)
  end

  # ---- 休憩回しを班をまたいで共有する班(現場の設定「すべての配置場所に入る」) ----
  test "休憩回しを共有する班: まとまりの全部の班で前のコマは変わらず、足した人は休憩回しとして後ろに入る" do
    east1 = Post.create!(name: "東1", rotation_type: "multi_post", rotation_group_code: "東エリア", base_post: true)
    east2 = Post.create!(name: "東2", rotation_type: "multi_post", rotation_group_code: "東エリア", base_post: true)
    north = Post.create!(name: "北口", rotation_type: "single_post", base_post: true)
    RotationGroup.create!(name: "東エリア", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    %w[佐藤 鈴木 高橋 田中].each { |name| staff(name) }
    assert_equal :created, DailyPlanBuilder.new(date: @date).call.status
    @group = RotationGroup.find_by!(name: "東エリア")
    assert SharedReliefScheduler.shared_on?(@group, @date), "休憩回しを共有している"
    before = table

    newcomer = add_late!("朝の追加", TEN)

    assert_equal before_ten(before), before_ten(table), "10:00 より前は、どの班も1マスも変わらない"
    record = SharedReliefScheduler.shared_record_for(@group, @date)
    assert_includes record["reliever_ids"].map(&:to_i), newcomer.id, "足した人は休憩回し"
    mine = slots.select { |s| s.staff_id == newcomer.id }
    assert mine.any? && mine.all? { |s| s.start_minute >= TEN }
    refute at(TEN, newcomer).rest?, "来てすぐ休憩には入らない"
    slots.select { |s| s.start_minute >= TEN }.group_by(&:start_minute).each do |minute, list|
      [ east1, east2, north ].each { |post| assert_equal 1, list.count { |s| s.duty? && s.post_id == post.id }, "#{ShiftClock.label(minute)} の「#{post.name}」は1人" }
    end
    assert_no_double_booking
  end

  # 再現(2026-11-26。開発の現場で起きた): その日の共有の記録があるのに、あとで共有しなくなった
  # (現場の設定を「ローテーションごと・配置場所ごとに付ける」に変えた・交代間隔を変えた)まとまりに人を足すと、
  # 作り直しで班のメンバーを書き直すときに、足した人が落ちて「入れるコマがありません」になっていた
  def setup_shared_then_split
    %w[東1 東2].each { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "東エリア", base_post: true) }
    north = Post.create!(name: "北口", rotation_type: "single_post", base_post: true)
    RotationGroup.create!(name: "東エリア", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    %w[佐藤 鈴木 高橋 田中 伊藤].each { |name| staff(name) }
    assert_equal :created, DailyPlanBuilder.new(date: @date).call.status
    east = RotationGroup.find_by!(name: "東エリア")
    north_group = RotationGroup.for_post!(north)
    assert SharedReliefScheduler.shared_on?(east, @date), "前提: 休憩回しを共有している"
    [ east, north_group ]
  end

  test "共有の記録がある日に現場の設定を「ごとに付ける」へ変えても、ローテーションに足した人は来た時刻からコマに入る" do
    east, north_group = setup_shared_then_split
    Current.site.update!(shared_relief: false)

    [ east, north_group ].each_with_index do |group, i|
      @group = group
      newcomer = add_late!("追加#{i + 1}", 15 * 60)
      mine = slots.select { |slot| slot.staff_id == newcomer.id }
      assert mine.any?, "「#{group.name}」に足した人のコマがある"
      assert mine.all? { |slot| slot.start_minute >= 15 * 60 }, "来た時刻(15:00)より前には入らない"
      assert mine.all? { |slot| slot.rotation_group_id == group.id }, "足した班に入る"
    end
    assert_no_double_booking
  end

  test "共有の記録がある日に交代間隔を変えて共有から外れても、足した人は来た時刻からコマに入る" do
    east, north_group = setup_shared_then_split
    north_group.update!(slot_duration_minutes: 60)

    @group = north_group
    newcomer = add_late!("北の追加", 15 * 60)
    mine = slots.select { |slot| slot.staff_id == newcomer.id }
    assert mine.any? && mine.all? { |slot| slot.start_minute >= 15 * 60 }
    assert east.slots_on(@date).exists?, "外れたほうの班の時間割も残る"
    assert_no_double_booking
  end

  # 東エリア 8:00〜17:00 と北口 10:00〜19:00(どちらも30分交代)が休憩回しを共有する
  def setup_offset_bundle
    %w[東1 東2].each { |name| Post.create!(name:, rotation_type: "multi_post", rotation_group_code: "東エリア", base_post: true) }
    @north = Post.create!(name: "北口", rotation_type: "single_post", base_post: true)
    RotationGroup.create!(name: "東エリア", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    RotationGroup.for_post!(@north).update!(start_time: Time.zone.parse("10:00"), end_time: Time.zone.parse("19:00"), slot_duration_minutes: 30)
    %w[佐藤 鈴木 高橋 田中].each { |name| staff(name) }
    assert_equal :created, DailyPlanBuilder.new(date: @date).call.status
    @east = RotationGroup.find_by!(name: "東エリア")
    @north_group = RotationGroup.for_post!(@north)
    assert SharedReliefScheduler.shared_on?(@north_group, @date)
  end

  test "始業のずれる班と共有: 9:40 に 10:00 始まりの班へ足しても、8:00 始まりの班の済んだコマは変えない" do
    setup_offset_bundle
    before = table
    @group = @north_group
    from = RotationScheduleGenerator.arrival_minute(@group, @date)
    assert_equal TEN, from, "まとまり全部の班のコマで決める(北口だけ見ると始業前で1日分になる)"
    newcomer = add_late!("朝の追加", from)

    assert_equal before_ten(before), before_ten(table)
    assert slots.select { |s| s.staff_id == newcomer.id }.all? { |s| s.start_minute >= TEN }
    assert_no_double_booking
  end

  test "終業のずれる班と共有: 17:30 に 17:00 で終わる班へ足しても、19:00 まで動く班の 17:30 より前は変えない" do
    setup_offset_bundle
    travel_to Time.zone.local(2026, 11, 25, 17, 20)
    before = table
    @group = @east
    from = RotationScheduleGenerator.arrival_minute(@group, @date)
    assert_equal 17 * 60 + 30, from, "東エリアは終わっていても、まとまりの北口がまだ動いている"
    add_late!("夕方の追加", from)

    early = ->(rows) { rows.select { |row| row[2] < from } }
    assert_equal early.(before), early.(table), "北口の 17:00〜17:30 も含め、17:30 より前は変わらない"
    assert_no_double_booking
  end

  # ---- 先に足した人の来た時刻は、あとから別の人を足しても守る ----
  def first_minute(person) = slots.select { |s| s.staff_id == person.id }.map(&:start_minute).min

  test "13:00 に来る人を足したあと、別の人を 12:30 から足しても、先の人は 13:00 より前に入らない" do
    setup_rotate
    travel_to Time.zone.local(2026, 11, 25, 11, 0)
    kato = add_late!("加藤", RotationScheduleGenerator.arrival_minute(@group, @date, at: "13:00"))
    assert_equal 13 * 60, first_minute(kato)

    travel_to Time.zone.local(2026, 11, 25, 12, 20)
    before = table
    yoshida = add_late!("吉田", RotationScheduleGenerator.arrival_minute(@group, @date))

    assert_equal 12 * 60 + 30, first_minute(yoshida)
    assert_equal 13 * 60, first_minute(kato), "加藤さんは 13:00 から"
    assert_equal before.select { |row| row[2] < 12 * 60 + 30 }, table.select { |row| row[2] < 12 * 60 + 30 }
    slots.select { |s| s.start_minute >= 12 * 60 + 30 }.group_by(&:start_minute).each do |minute, list|
      [ @a, @b ].each { |post| assert_equal 1, list.count { |s| s.duty? && s.post_id == post.id }, "#{ShiftClock.label(minute)} の「#{post.name}」は1人" }
    end
    assert_no_double_booking
  end

  test "16:30 に来る人を足したあと、別の人を 12:30 から足しても、先の人は 16:30 より前に入らない" do
    setup_rotate
    travel_to Time.zone.local(2026, 11, 25, 11, 0)
    ogawa = add_late!("小川", RotationScheduleGenerator.arrival_minute(@group, @date, at: "16:30"))
    kobayashi = add_late!("小林", RotationScheduleGenerator.arrival_minute(@group, @date, at: "12:30"))

    assert_equal 16 * 60 + 30, first_minute(ogawa)
    assert_equal 12 * 60 + 30, first_minute(kobayashi)
    assert_no_double_booking
  end

  test "遅く来た人がいる日に、設定の変更などで作り直しても(1日分)、その人は来た時刻より前に入らない。最初のコマから休憩の人はそのまま" do
    setup_rotate
    resting_first = @people.find { |person| at(8 * 60, person).rest? }
    kato = add_late!("加藤", 13 * 60)

    assert RotationScheduleGenerator.new(@group, date: @date).call

    assert_equal 13 * 60, first_minute(kato)
    assert_equal 8 * 60, first_minute(resting_first), "最初のコマが休憩だった人を遅く来た人とまちがえない"
  end

  test "一括で作り直しても(新しく作る)、遅れて来る人は来た時刻から。来た時刻はその日だけで、翌日には持ち越さない" do
    setup_rotate
    kato = add_late!("加藤", 13 * 60)
    result = StaffAllocator.new(posts: [ @a, @b ], staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
    assert_equal 13 * 60, first_minute(kato)
    assert_equal({ kato.id => 13 * 60 }, RotationGroupStaff.arrivals_on(@date))
    assert_empty RotationGroupStaff.arrivals_on(@date + 1)
  end

  test "名札を手動で動かしてコマが途中で抜けても、次の作り直しで来た時刻を守る" do
    setup_rotate
    kato = add_late!("加藤", 13 * 60)
    # 加藤さんの 14:00 のコマを、ほかの人のコマにしてしまう(名札を動かした)
    slot = slots.find { |s| s.staff_id == kato.id && s.start_minute == 14 * 60 }
    slot.update!(staff_id: @people.first.id)
    ScheduleSlot.where(work_date: @date, staff_id: @people.first.id, start_time: slot.start_time).where.not(id: slot.id).delete_all

    assert RotationScheduleGenerator.new(@group, date: @date).call
    assert_equal 13 * 60, first_minute(kato)
  end

  test "ローテーションから外すと、来た時刻も消える" do
    setup_rotate
    kato = add_late!("加藤", 13 * 60)
    @group.set_staffs_on!(@date, @people.map(&:id))
    assert_empty RotationGroupStaff.arrivals_on(@date)
    @group.add_staff_on!(@date, kato)
    assert RotationScheduleGenerator.new(@group, date: @date).call
    assert_equal 8 * 60, first_minute(kato), "入れ直すと最初から"
  end

  test "休憩回しを共有する班: 13:00 に来る人を足したあと、別の人を 12:30 から足しても、先の人は 13:00 より前に入らない" do
    setup_offset_bundle
    @group = @east
    travel_to Time.zone.local(2026, 11, 25, 11, 0)
    kato = add_late!("加藤", RotationScheduleGenerator.arrival_minute(@group, @date, at: "13:00"))
    assert_equal 13 * 60, first_minute(kato)

    travel_to Time.zone.local(2026, 11, 25, 12, 20)
    yoshida = add_late!("吉田", RotationScheduleGenerator.arrival_minute(@group, @date))
    assert_equal 13 * 60, first_minute(kato), "加藤さんは 13:00 から"
    assert_operator first_minute(yoshida), :>=, 12 * 60 + 30
    assert_no_double_booking
  end

  test "選べる時刻の範囲は、足す先のローテーションの始まりから(共有しているまとまり全体ではない)" do
    setup_offset_bundle
    travel_to Time.zone.local(2026, 11, 25, 9, 0)
    assert_equal "来る時刻は 10:00〜18:30 の間で選んでください。", RotationScheduleGenerator.arrival(@north_group, @date, at: "09:00").error
    assert_equal TEN, RotationScheduleGenerator.arrival_minute(@north_group, @date, at: "10:00")
  end

  test "休憩回しを共有する班: ［配置から時間割まで作る］で作り直しても、遅れて来る人は来た時刻から" do
    setup_offset_bundle
    @group = @east
    travel_to Time.zone.local(2026, 11, 25, 11, 0)
    kato = add_late!("加藤", RotationScheduleGenerator.arrival_minute(@group, @date, at: "13:00"))

    assert_equal :created, DailyPlanBuilder.new(date: @date).call.status
    assert_equal 13 * 60, first_minute(kato)
    assert_equal({ kato.id => 13 * 60 }, RotationGroupStaff.arrivals_on(@date))
    assert_no_double_booking
  end

  test "同じ人が同じ日に昼の班と夜勤の班にいても、来る時刻は班ごとの行に持ち、ほかの班へ書かない" do
    setup_rotate
    kato = staff("両方の加藤")
    night_post = active_post("夜の門", "夜の班")
    night = RotationGroup.create!(name: "夜の班", rotation_type: "multi_post", start_time: Time.zone.parse("22:00"),
                                  end_time: Time.zone.parse("06:00"), slot_duration_minutes: 60)
    night.post_ids = [ night_post.id ]
    night.add_staff_on!(@date, kato, arrival_minute: 24 * 60)
    @group.add_staff_on!(@date, kato)

    assert RotationScheduleGenerator.new(@group, date: @date).call
    assert RotationScheduleGenerator.new(night, date: @date).call
    assert_nil @group.rotation_group_staffs.find_by(staff: kato, work_date: @date).arrival_minute, "昼の班の行は最初から"
    assert_equal 24 * 60, night.rotation_group_staffs.find_by(staff: kato, work_date: @date).arrival_minute
    assert_equal 8 * 60, slots.select { |s| s.staff_id == kato.id && s.rotation_group_id == @group.id }.map(&:start_minute).min
    assert_equal 24 * 60, slots.select { |s| s.staff_id == kato.id && s.rotation_group_id == night.id }.map(&:start_minute).min
  end

  test "休憩回しを共有する班: 足した人は、来たコマでは休憩に入らない(何人足しても)" do
    setup_offset_bundle
    @group = @east
    [ 10 * 60, 11 * 60 + 30, 12 * 60 + 30, 14 * 60 ].each_with_index do |minute, i|
      newcomer = add_late!("足した#{i + 1}", minute)
      assert at(minute, newcomer), "#{ShiftClock.label(minute)} から入る"
      refute at(minute, newcomer).rest?, "#{ShiftClock.label(minute)} に来た人は、そのコマで休まない"
    end
    assert_no_double_booking
  end
end
