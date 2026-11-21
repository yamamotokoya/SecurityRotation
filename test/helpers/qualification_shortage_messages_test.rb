require "test_helper"

# 時間割の画面の資格の知らせは、コマごとに「その時間にその配置場所へ入っている人」で数える
# (班の中だけで回すと、交代で資格の無い人が資格の要る配置場所に入ることがあるため)
class QualificationShortageMessagesTest < ActionView::TestCase
  tests RotationGroupsHelper

  setup do
    @date = Date.current + 200
    Current.work_date = @date
    @license = Qualification.create!(name: "施設警備2級")
  end

  def active_post(name, type, code: nil, required: 1)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name, qualified: false)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      s.staff_qualifications.create!(qualification: @license) if qualified
    end
  end

  def needs_license(post, count = 1) = post.post_qualification_requirements.create!(qualification: @license, required_count: count)

  def run_day!(posts)
    result = StaffAllocator.new(posts:, staffs: Staff.attending_on(@date).to_a, date: @date).call
    RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: result.assignments)
  end

  # 画面は1回の表示ごとに作り直すので、テストでも時間割を変えたら読み直す
  def shortages(group)
    @qualification_shortage_books = nil
    qualification_shortages_for(group, @date)
  end

  def messages_for(post) = shortages(ScheduleSlot.where(work_date: @date, post:).first.rotation_group)

  test "交代ありの配置の資格の要る配置場所を、資格者1人と資格の無い人で回すと、資格の無い人が入るコマを知らせる" do
    gate = active_post("資格ゲート", "single_post").tap { |post| needs_license(post) }
    staff("資格者", qualified: true)
    staff("無資格")
    run_day!([ gate ])

    message = messages_for(gate).sole
    assert_match(/\A08:30〜09:00、09:30〜10:00、10:30〜11:00、11:30〜12:00、12:30〜13:00、13:30〜14:00 ほか3回 は資格者（資格者さん）が休憩中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません\z/, message)
  end

  test "班の中の資格の要る配置場所も、コマごとに知らせる" do
    gate = active_post("資格ゲート", "multi_post", code: "検証班").tap { |post| needs_license(post) }
    lot = active_post("駐車場", "multi_post", code: "検証班")
    staff("資格者", qualified: true)
    staff("無資格1")
    staff("無資格2")
    run_day!([ gate, lot ])

    assert_match(/「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません/, messages_for(gate).sole)
  end

  test "続いたコマは1つの時間にまとめ、手動で入れ替えたあとは今の時間割のとおりに出る" do
    gate = active_post("資格ゲート", "single_post").tap { |post| needs_license(post) }
    holder = staff("資格者", qualified: true)
    staff("無資格")
    run_day!([ gate ])

    # 09:30〜10:00 の資格者のコマ(待機・休憩)と、資格の無い人のゲートのコマを入れ替えて、08:30〜10:00 を資格の無い人の続きにする
    at = ->(time) { ScheduleSlot.where(work_date: @date, start_time: Time.zone.parse(time)) }
    on_gate = at.("09:00").find_by!(staff: holder)
    off_gate = at.("09:00").where.not(staff: holder).sole
    on_gate.update!(staff: off_gate.staff)
    off_gate.update!(staff: holder)

    assert_match(/\A08:30〜10:00、10:30〜11:00/, messages_for(gate).sole)

    # 資格者を1日ゲートに入れ直すと、知らせは消える
    ScheduleSlot.where(work_date: @date, post: gate).find_each { |slot| slot.update!(staff: holder) }
    ScheduleSlot.where(work_date: @date, post: nil).find_each { |slot| slot.update!(staff: Staff.find_by!(name: "無資格")) }
    assert_empty messages_for(gate)
  end

  test "班をまたいで休憩回しを共有する班も、資格者の休憩中のコマだけ知らせ、資格者が増えればそのコマは減る" do
    Site.update_all(shared_relief: true)
    gate = active_post("資格ゲート", "single_post").tap { |post| needs_license(post) }
    lot = active_post("駐車場", "single_post")
    staff("資格者", qualified: true)
    3.times { |i| staff("無資格#{i + 1}") }
    run_day!([ gate, lot ])

    assert SharedReliefScheduler.shared_on?(ScheduleSlot.where(work_date: @date, post: gate).first.rotation_group, @date), "前提: 共有している"
    assert_match(/ は資格者（資格者さん）が休憩中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません\z/, messages_for(gate).sole)
    gaps = -> { ScheduleSlot.where(work_date: @date, post: gate).includes(:staff).count { |slot| !slot.staff.staff_qualifications.exists? } }
    with_one = gaps.()

    # 5人で2席なので、休憩を偏らせずに資格者2人のどちらかがいつも入ることはできない(休憩を優先する)。資格の無い人が入るコマは減る
    staff("資格者2", qualified: true)
    run_day!([ gate, lot ])
    assert_operator gaps.(), :<, with_one
    assert_match(/資格者（資格者2さん・資格者さん）が休憩中のため/, messages_for(gate).sole)
  end

  test "例外配置で資格の無い人が入ったコマも知らせ、ほかの班から入った人も合わせて数える" do
    gate = active_post("資格ゲート", "fixed").tap { |post| needs_license(post) }
    lot = active_post("駐車場", "fixed")
    holder = staff("資格者", qualified: true)
    helper_staff = staff("無資格")
    run_day!([ gate, lot ])
    gate_group = ScheduleSlot.where(work_date: @date, post: gate).first.rotation_group
    lot_group = ScheduleSlot.where(work_date: @date, post: lot).first.rotation_group
    assert_empty messages_for(gate), "前提: 固定配置で資格者がずっと入っている"

    # 資格者を10:00〜だけ休憩にすると、そのコマはゲートに人がいない(空き)ので資格の知らせは出さない
    gate_group.schedule_overrides.create!(staff: holder, start_time: Time.zone.parse("10:00"), work_date: @date, slot_type: :rest)
    RotationScheduleGenerator.new(gate_group, date: @date).call
    assert_empty messages_for(gate)

    # 駐車場の班の資格の無い人を、10:00〜だけ例外で資格ゲートへ入れると、知らせが出る
    lot_group.schedule_overrides.create!(staff: helper_staff, start_time: Time.zone.parse("10:00"), work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(lot_group, date: @date).call
    assert_equal [ "10:00〜10:30 は資格者（資格者さん）が休憩中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません" ], messages_for(gate)
    assert_equal messages_for(gate), shortages(lot_group), "例外で入った班の表にも同じ知らせが出る"
  end

  test "資格者が2名要る配置場所に、資格者1人と資格の無い人がいるコマは「足りません」と出す" do
    gate = active_post("資格ゲート", "fixed", required: 2).tap { |post| needs_license(post, 2) }
    staff("資格者", qualified: true)
    staff("無資格")
    run_day!([ gate ])

    assert_equal [ "08:00〜17:00 の「資格ゲート」（必要な資格: 施設警備2級・2名）に資格者が足りません" ], messages_for(gate)
  end

  def group_with_post(name, from: "08:00", to: "10:00", minutes: 30)
    group = RotationGroup.create!(name:, rotation_type: "single_post", start_time: Time.zone.parse(from),
                                  end_time: Time.zone.parse(to), slot_duration_minutes: minutes)
    post = Post.create!(name: "#{name}の持ち場", required_count: 1, rotation_type: "single_post")
    group.posts << post
    [ group, post ]
  end

  def fill!(group, *people)
    group.set_staffs_on!(@date, people.map(&:id))
    RotationScheduleGenerator.new(group, date: @date).call
  end

  test "夜勤の翌日の時間は「翌02:00〜翌03:00」の形で出る" do
    group, post = group_with_post("夜勤ゲート", from: "22:00", to: "06:00", minutes: 60)
    needs_license(post)
    fill!(group, staff("夜の資格者", qualified: true), staff("夜の無資格"))

    unqualified = group.slots_on(@date).duty.includes(:staff).reject { |slot| slot.staff.name == "夜の資格者" }.sort_by(&:start_minute)
    assert unqualified.any? { |slot| slot.start_label.start_with?("翌") }, "前提: 翌日のコマにも資格の無い人が入る"
    times = unqualified.map { |slot| "#{slot.start_label}〜#{slot.end_label}" }.join("、")
    assert_equal [ "#{times} は資格者（夜の資格者さん）が休憩中のため、「夜勤ゲートの持ち場」（必要な資格: 施設警備2級）に資格者がいません" ], shortages(group)
  end

  test "交代時間の違う班の人が同じ配置場所に入っても、開始時刻ではなく時間の重なりで数える" do
    gate_group, gate = group_with_post("60分の班", minutes: 60)
    needs_license(gate)
    other_group, = group_with_post("30分の班", minutes: 30)
    holder = staff("ゲートの資格者", qualified: true)
    helper_staff = staff("応援の無資格")
    fill!(gate_group, holder)
    fill!(other_group, helper_staff)

    # 30分の班の人が 08:30〜09:00 だけ資格ゲートに入る。60分の班の資格者が 08:00〜09:00 にいるので、足りている
    other_group.schedule_overrides.create!(staff: helper_staff, start_time: Time.zone.parse("08:30"), work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(other_group, date: @date).call
    assert_empty shortages(gate_group)
    assert_empty shortages(other_group)

    # 資格者を 09:00〜10:00 だけ休憩にし、無資格の人を 09:30〜10:00 だけ入れると、その30分だけ知らせる
    gate_group.schedule_overrides.create!(staff: holder, start_time: Time.zone.parse("09:00"), work_date: @date, slot_type: :rest)
    RotationScheduleGenerator.new(gate_group, date: @date).call
    other_group.schedule_overrides.create!(staff: helper_staff, start_time: Time.zone.parse("09:30"), work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(other_group, date: @date).call
    expected = [ "09:30〜10:00 は資格者（ゲートの資格者さん）が休憩中のため、「60分の班の持ち場」（必要な資格: 施設警備2級）に資格者がいません" ]
    assert_equal expected, shortages(gate_group)
    assert_equal expected, shortages(other_group), "ほかの班の配置場所は、この班の人が入った時間だけ"
  end

  test "人ごとの表では、ほかの班の配置場所の知らせを、その配置場所の班の欄にだけ出す" do
    gate_group, gate = group_with_post("ゲートの班")
    needs_license(gate)
    other_group, = group_with_post("駐車場の班")
    fill!(gate_group, staff("ゲートの資格者", qualified: true))
    helper_staff = staff("応援の無資格")
    fill!(other_group, helper_staff)
    gate_group.schedule_overrides.create!(staff: gate_group.staffs_on(@date).first, start_time: Time.zone.parse("08:30"), work_date: @date, slot_type: :rest)
    RotationScheduleGenerator.new(gate_group, date: @date).call
    other_group.schedule_overrides.create!(staff: helper_staff, start_time: Time.zone.parse("08:30"), work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(other_group, date: @date).call

    board = ->(group) { { rotation_group: group, schedule_slots: group.slots_on(@date).to_a } }
    shown = [ gate_group.id, other_group.id ]
    qual = ->(messages) { messages.select { |_, css| css.include?("qual-status") }.map(&:first) }
    assert_equal 1, qual.(group_caution_messages(board.(gate_group), nil, shown_group_ids: shown)).size
    assert_empty qual.(group_caution_messages(board.(other_group), nil, shown_group_ids: shown)), "人ごとの表では2回並べない"
    assert_equal 1, qual.(group_caution_messages(board.(other_group), nil)).size, "その班だけの表には出す"
  end

  test "班が多く交代の短い現場でも、資格の知らせの読み込みの回数は班の数で増えない" do
    count_queries = lambda do |groups|
      @qualification_shortage_books = nil
      queries = 0
      counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { groups.each { |group| qualification_shortages_for(group, @date) } }
      queries
    end
    build = lambda do |prefix, size|
      size.times.map do |i|
        group, post = group_with_post("#{prefix}#{i}", from: "06:00", to: "22:00", minutes: 15)
        needs_license(post)
        fill!(group, staff("#{prefix}資格#{i}", qualified: true), staff("#{prefix}無資格#{i}"))
        group
      end
    end

    few = build.("少", 2)
    few_queries = count_queries.(few)
    many = few + build.("多", 8)
    many_queries = count_queries.(many)
    assert_equal few_queries, many_queries, "2班でも10班でも同じ回数"
    assert_operator many_queries, :<=, 8
  end
  test "班に資格者が1人もいないときは、その旨を添える" do
    gate = active_post("資格ゲート", "single_post").tap { |post| needs_license(post) }
    staff("無資格1")
    staff("無資格2")
    run_day!([ gate ])

    assert_equal [ "08:00〜17:00 の「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません（ローテーションに資格者がいません）" ], messages_for(gate)
  end

  test "資格者を例外で待機にしたコマは「待機中」と出す" do
    gate = active_post("資格ゲート", "fixed").tap { |post| needs_license(post) }
    lot = active_post("駐車場", "fixed")
    holder = staff("田中", qualified: true)
    plain = staff("佐藤")
    run_day!([ gate, lot ])
    group = ScheduleSlot.where(work_date: @date, post: gate).first.rotation_group
    lot_group = ScheduleSlot.where(work_date: @date, post: lot).first.rotation_group
    group.schedule_overrides.create!(staff: holder, start_time: Time.zone.parse("12:00"), work_date: @date, slot_type: :standby)
    RotationScheduleGenerator.new(group, date: @date).call
    lot_group.schedule_overrides.create!(staff: plain, start_time: Time.zone.parse("12:00"), work_date: @date, slot_type: :duty, post: gate)
    RotationScheduleGenerator.new(lot_group, date: @date).call

    assert_equal [ "12:00〜12:30 は資格者（田中さん）が待機中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません" ], messages_for(gate)
  end
  test "共有の班の休憩回しの資格者の休憩がほかの班に書かれていても、「休憩中のため」と出す" do
    gate_group, gate = group_with_post("ゲートの班")
    needs_license(gate)
    lot_group, lot = group_with_post("駐車場の班")
    plain = staff("無資格")
    reliever = staff("休憩回しの資格者", qualified: true)
    at = ->(time) { [ Time.zone.parse(time), Time.zone.parse(time) + 30.minutes ] }
    from, to = at.("08:00")
    gate_group.schedule_slots.create!(work_date: @date, staff: plain, post: gate, start_time: from, end_time: to, slot_type: :duty)
    # 休憩回しの人の休憩は、その人がいちばん多く入った班(ここでは駐車場の班)に書かれる
    lot_group.schedule_slots.create!(work_date: @date, staff: reliever, post: nil, start_time: from, end_time: to, slot_type: :rest)
    lot_group.schedule_slots.create!(work_date: @date, staff: reliever, post: lot, start_time: to, end_time: to + 30.minutes, slot_type: :duty)
    SharedReliefScheduler.save!(Current.site.id, @date, { "group_ids" => [ gate_group.id, lot_group.id ], "reliever_ids" => [ reliever.id ],
                                                          "regulars" => { gate_group.id.to_s => [ plain.id ], lot_group.id.to_s => [] } })

    assert_equal [ "08:00〜08:30 は資格者（休憩回しの資格者さん）が休憩中のため、「ゲートの班の持ち場」（必要な資格: 施設警備2級）に資格者がいません" ],
                 shortages(gate_group)
  end

  test "資格者が休憩中のための知らせは弱い見た目、班に資格者がいない知らせは今の強さ" do
    gate = active_post("資格ゲート", "single_post").tap { |post| needs_license(post) }
    staff("資格者", qualified: true)
    staff("無資格")
    run_day!([ gate ])
    group = ScheduleSlot.where(work_date: @date, post: gate).first.rotation_group
    board = { rotation_group: group, schedule_slots: group.slots_on(@date).to_a }
    assert_equal [ "qual-status qual-status-resting" ], group_caution_messages(board, nil).map(&:last)

    StaffQualification.where(qualification: @license).destroy_all
    @group_cautions = nil
    @qualification_shortage_books = nil
    assert_equal [ "qual-status qual-status-short" ], group_caution_messages(board, nil).map(&:last)
  end
end
