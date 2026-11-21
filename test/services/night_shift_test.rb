require "test_helper"

# 夜勤(日をまたぐ班)の時間割。夜勤の日付は始まった日で、終業が始業以前なら翌日の終業(最長24時間)。
# 決まりは ShiftClock の先頭
class NightShiftTest < ActiveSupport::TestCase
  include RecordTestHelper

  setup do
    @date = Date.current
    @staffs = []
  end

  def active_post(name, type: "single_post", code: nil, required: 1)
    Post.create!(name:, rotation_type: type, rotation_group_code: code, required_count: required)
      .tap { |post| post.post_activations.create!(active_date: @date) }
  end

  def staff(name)
    Staff.create!(name:).tap do |s|
      s.work_histories.create!(work_date: @date)
      @staffs << s
    end
  end

  # 時間割を作る前に、班の時間を決めておく(一括生成は、同じ名前の班の時間設定をそのまま使う)
  def group(name, from, to, minutes: 60, type: "multi_post", style: :rotate)
    RotationGroup.create!(name:, rotation_type: type, rotation_style: style, start_time: Time.zone.parse(from),
                          end_time: Time.zone.parse(to), slot_duration_minutes: minutes)
  end

  def generate!(assignments: nil) = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments:)

  def time_labels(group) = RotationScheduleGenerator.new(group, date: @date).time_slots.map { |a, b| "#{group.clock_label(a)}〜#{group.clock_label(b, ending: true)}" }

  def slots_of(group) = group.slots_on(@date).includes(:rotation_group).to_a.sort_by { |slot| [ slot.start_minute, slot.staff_id ] }

  def rest_counts = @staffs.to_h { |s| [ s.name, ScheduleSlot.where(work_date: @date, staff: s, slot_type: %w[rest standby]).count ] }

  def assert_no_double_booking
    double = ScheduleSlot.where(work_date: @date, staff_id: @staffs.map(&:id)).includes(:rotation_group).to_a
      .combination(2).select { |a, b| a.staff_id == b.staff_id && ScheduleSlot.ranges_overlap?(a.real_range, b.real_range) }
    assert_empty double.map { |a, b| "#{a.staff.name} #{a.time_range_label} / #{b.time_range_label}" }, "同じ人を同じ時間に二重に入れない"
  end

  # --- コマの刻み ---

  test "22:00〜翌6:00 の60分交代は、翌朝6時までの8コマになり、翌日の時刻は「翌」を付けて書く" do
    night = group("夜勤班", "22:00", "06:00", type: "single_post")

    assert_equal "22:00〜翌06:00", night.hours_label
    assert_equal %w[22:00〜23:00 23:00〜翌00:00 翌00:00〜翌01:00 翌01:00〜翌02:00 翌02:00〜翌03:00
                    翌03:00〜翌04:00 翌04:00〜翌05:00 翌05:00〜翌06:00], time_labels(night)
  end

  test "17:00〜翌9:00 は16コマ、9:00〜翌9:00 は24時間の当務として24コマになる" do
    evening = group("当務班", "17:00", "09:00", type: "single_post")
    full = group("24時間班", "09:00", "09:00", type: "single_post")

    assert_equal 16, time_labels(evening).size
    assert_equal "翌08:00〜翌09:00", time_labels(evening).last
    assert_equal 24, time_labels(full).size
    assert_equal %w[09:00〜10:00 翌08:00〜翌09:00], [ time_labels(full).first, time_labels(full).last ]
    assert_equal "09:00〜翌09:00（24時間）", full.hours_label
    assert full.full_day?
    assert_not evening.full_day?
  end

  test "夜中の0時をまたぐコマ(23:30〜翌00:30)も、その長さで休憩を数える" do
    night = group("夜勤班", "22:30", "06:30", type: "single_post")
    post = active_post("夜間ゲート")
    night.post_ids = [ post.id ]
    night.set_staffs_on!(@date, [ staff("夜1").id, staff("夜2").id ])

    assert RotationScheduleGenerator.new(night, date: @date).call

    crossing = slots_of(night).find { |slot| slot.start_label == "23:30" }
    assert_equal "23:30〜翌00:30", crossing.time_range_label
    assert_equal 60, crossing.duration_minutes
    summary = RestSummary.new(@date)
    assert_equal [ 240, 240 ], @staffs.map { |s| summary.minutes_for(s) }, "8時間を2人で交代するので、1人4時間ずつ休む"
  end

  test "仮眠: 翌2:00 のコマだけ交代の間隔を180分にすると、翌2:00〜翌5:00 の長いコマができ、あとのコマもずれる" do
    night = group("夜勤班", "22:00", "06:00", type: "single_post")
    night.rotation_group_time_rules.create!(start_time: Time.zone.parse("02:00"), end_time: Time.zone.parse("05:00"), slot_duration_minutes: 180)

    assert_equal %w[22:00〜23:00 23:00〜翌00:00 翌00:00〜翌01:00 翌01:00〜翌02:00 翌02:00〜翌05:00 翌05:00〜翌06:00], time_labels(night)
  end

  test "始業より前の時刻(例: 7:00)のコマの例外は、昼の班では今までどおり当日のまま" do
    day = group("昼班", "08:00", "12:00", type: "single_post")

    assert_equal "08:00〜12:00", day.hours_label
    assert_equal 7 * 60, day.day_minute(Time.zone.parse("07:00"))
    assert_equal %w[08:00〜09:00 09:00〜10:00 10:00〜11:00 11:00〜12:00], time_labels(day)
  end

  # --- 時間割を作る ---

  test "夜勤の班も、班の中で余っている人が順番に休み、コマは始まった日の時間割に入る" do
    group("夜間巡回", "22:00", "06:00")
    posts = %w[夜間正門 夜間通用口].map { |name| active_post(name, type: "multi_post", code: "夜間巡回") }
    3.times { |i| staff("夜勤#{i + 1}") }

    generate!
    night = RotationGroup.find_by!(name: "夜間巡回")
    slots = slots_of(night)

    assert_equal 8 * 3, slots.size
    assert slots.all? { |slot| slot.work_date == @date }, "夜勤のコマは始まった日の分"
    assert_equal "22:00", slots.first.start_label
    assert_equal "翌05:00〜翌06:00", slots.last.time_range_label
    slots.group_by(&:start_minute).each_value do |list|
      assert_equal posts.map(&:id).sort, list.select(&:duty?).map(&:post_id).sort, "#{list.first.start_label} の配置場所が全部埋まる"
    end
    counts = rest_counts.values
    assert_operator counts.max - counts.min, :<=, 1, "休憩の差がコマ1つ以内: #{rest_counts}"
    assert_no_double_booking
  end

  test "日をまたいだコマ(翌2:00)の例外配置の休憩は、作り直しても守られる" do
    group("夜間巡回", "22:00", "06:00")
    %w[夜間正門 夜間通用口].each { |name| active_post(name, type: "multi_post", code: "夜間巡回") }
    3.times { |i| staff("夜勤#{i + 1}") }
    generate!
    night = RotationGroup.find_by!(name: "夜間巡回")
    worker = slots_of(night).find { |slot| slot.start_label == "翌02:00" && slot.duty? }
    night.schedule_overrides.create!(staff: worker.staff, work_date: @date, start_time: worker.start_time, next_day: true, slot_type: :rest)

    assert RotationScheduleGenerator.new(night, date: @date).call

    slot = night.slots_on(@date).find_by!(staff: worker.staff, start_time: worker.start_time, next_day: true)
    assert slot.rest?, "翌02:00 の例外の休憩が入る"
    assert_equal "翌02:00〜翌03:00", slot.time_range_label
  end

  test "昼の班(8:00〜17:00)と夜勤の班(22:00〜翌6:00)が同じ日にあっても、どちらの時間割もできる" do
    group("昼巡回", "08:00", "17:00")
    group("夜間巡回", "22:00", "06:00")
    %w[昼正門 昼東門].each { |name| active_post(name, type: "multi_post", code: "昼巡回") }
    %w[夜間正門 夜間通用口].each { |name| active_post(name, type: "multi_post", code: "夜間巡回") }
    6.times { |i| staff("出勤#{i + 1}") }

    results = generate!

    assert results.all? { |r| r[:success] }
    day = RotationGroup.find_by!(name: "昼巡回")
    night = RotationGroup.find_by!(name: "夜間巡回")
    assert_equal "08:00〜09:00", slots_of(day).first.time_range_label
    assert_equal "翌05:00〜翌06:00", slots_of(night).last.time_range_label
    assert_empty day.slots_on(@date).pluck(:staff_id) & night.slots_on(@date).pluck(:staff_id), "昼と夜で同じ人は使わない"
    assert_no_double_booking
  end

  test "班をまたぐ休憩回し: 刻みのそろう夜勤の班どうしは共有し、昼の班とは共有しない。勤務時間の重ならない班には「そろえて」と出さない" do
    Site.update_all(shared_relief: true)
    group("昼巡回", "08:00", "17:00")
    %w[昼正門 昼東門].each { |name| active_post(name, type: "multi_post", code: "昼巡回") }
    group("夜間A", "22:00", "06:00", type: "single_post")
    group("夜間B", "22:00", "06:00", type: "single_post")
    active_post("夜間A")
    active_post("夜間B")
    8.times { |i| staff("出勤#{i + 1}") }

    generate!
    groups = RotationGroup.where(name: %w[昼巡回 夜間A 夜間B]).to_a
    night_ids = groups.reject { |g| g.name == "昼巡回" }.map(&:id)

    assert_equal night_ids.sort, SharedReliefScheduler.shared_records(groups.first.site_id, @date).first["group_ids"].sort, "夜勤の2班で休憩回しを共有する"
    assert_empty SharedReliefScheduler.unshared_groups(groups, @date), "昼の班と夜勤の班は勤務時間が重ならないので知らせない"
    night_slots = ScheduleSlot.where(work_date: @date, rotation_group_id: night_ids).includes(:rotation_group).to_a
    assert night_slots.any?(&:rest?), "夜勤の休憩回しが入る"
    night_slots.select(&:duty?).group_by(&:start_minute).each_value do |list|
      assert_equal 2, list.size, "#{list.first.start_label} の夜間A・夜間B が1人ずつ埋まる"
    end
    assert_no_double_booking
  end

  test "「配置場所は固定」の夜勤の班も、持ち場の人は動かず、休憩回しの人が翌朝まで順に入る" do
    group("夜間固定", "22:00", "06:00", style: :stay)
    posts = %w[夜間D 夜間E].map { |name| active_post(name, type: "multi_post", code: "夜間固定") }
    keepers = posts.to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    staff("休憩回し")

    generate!(assignments: keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] })
    night = RotationGroup.find_by!(name: "夜間固定")

    keepers.each do |post, s|
      assert_equal [ post.id ], night.slots_on(@date).where(staff: s, slot_type: :duty).distinct.pluck(:post_id), "#{s.name}さんは1日「#{post.name}」だけ"
      assert night.slots_on(@date).where(staff: s, slot_type: :rest).exists?, "#{s.name}さんにも休憩が入る"
    end
    assert_equal "翌05:00〜翌06:00", slots_of(night).last.time_range_label
    assert_no_double_booking
  end

  # --- 二重配置の確かめ ---

  test "当務明け(17:00〜翌9:00)の人を、次の日の朝8:00のコマへ入れ替えようとすると止める" do
    evening = group("当務班", "17:00", "09:00", type: "single_post")
    morning_group = group("朝班", "08:00", "17:00", type: "single_post")
    noon_group = group("昼班", "08:00", "17:00", type: "single_post")
    worker = staff("当務の人")
    other = staff("朝の人")
    record_slot(evening, worker, "08:00", "09:00", date: @date, next_day: true) # 当務の最後のコマ(翌08:00〜翌09:00)
    morning = record_slot(morning_group, other, "08:00", "09:00", date: @date + 1)
    record_slot(noon_group, worker, "13:00", "14:00", date: @date + 1)

    error = assert_raises(StaffDaySwap::Error) do
      StaffDaySwap.new(date: @date + 1, staff_a_id: other.id, group_a: morning_group, staff_b_id: worker.id, group_b: noon_group).call
    end
    assert_match(/重なる/, error.message)
    assert_equal other, morning.reload.staff
  end

  # --- 記録 ---

  test "記録: 夜勤の班がある日は、翌日の終業 + 30分に書き写し、日をまたいだコマは「翌02:00」で残る" do
    date = @date - 2
    day = record_group("昼班", start_at: "08:00", end_at: "17:00")
    night = record_group("夜勤班", start_at: "22:00", end_at: "06:00")
    post = active_post("夜間ゲート")
    worker = staff("夜勤の人")
    record_slot(day, staff("昼の人"), "08:00", "09:00", date:, post:)
    record_slot(night, worker, "02:00", "03:00", date:, post:, next_day: true)
    recorder = ScheduleRecorder.new(sites(:one))

    assert_equal at_time(date + 1, "06:30"), recorder.recordable_at(date)
    assert recorder.record!(date)

    record = ScheduleRecord.find_by!(work_date: date, staff_name: "夜勤の人")
    assert_equal %w[翌02:00 翌03:00], [ record.start_time, record.end_time ]
    assert_equal at_time(date + 1, "02:00"), record.starts_at
    book = ScheduleRecordBook.new(ScheduleRecord.where(work_date: date).to_a)
    assert_equal [ "夜勤の人" ], book.at("翌02:30").map(&:staff_name), "翌2:30 にいた人が引ける"
    assert_empty book.at("02:30"), "その日の2:30(夜勤の前)には誰もいない"
    assert_equal %w[08:00 翌02:00], book.entries.map(&:start_time), "翌日のコマは後ろに並ぶ"
  end

  test "記録: 17:00〜翌9:00 と 9:00〜翌9:00 の班は、翌日の9:30に書き写す" do
    [ [ "17:00", "09:00" ], [ "09:00", "09:00" ] ].each_with_index do |(from, to), i|
      date = @date - 3 - i
      group = record_group("当務#{i}", start_at: from, end_at: to)
      record_slot(group, staff("当務#{i}の人"), "08:00", "09:00", date:, next_day: true)

      assert_equal at_time(date + 1, "09:30"), ScheduleRecorder.new(sites(:one)).recordable_at(date), "#{from}〜#{to}"
    end
  end

  # --- 班の時間をあとから変えたとき ---

  test "班の開始・終了時刻をあとから変えても、作り直していない日のコマは作ったときの翌日の印のまま読む" do
    date = @date - 2
    night = group("夜勤班", "22:00", "06:00", type: "single_post")
    post = active_post("夜間ゲート")
    night.post_ids = [ post.id ]
    night.set_staffs_on!(date, [ staff("夜1").id, staff("夜2").id ])
    assert RotationScheduleGenerator.new(night, date:).call
    labels = night.slots_on(date).to_a.sort_by(&:start_minute).map(&:time_range_label)
    assert_equal "翌05:00〜翌06:00", labels.last

    night.update_columns(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("17:00")) # 昼の班に変えた(この日は作り直さない)

    assert_equal labels, night.slots_on(date).to_a.sort_by(&:start_minute).map(&:time_range_label), "読み方は変わらない"
    recorder = ScheduleRecorder.new(sites(:one))
    assert_equal at_time(date + 1, "06:30"), recorder.recordable_at(date), "書き写しは翌朝の終わりのあと(1日ずれない)"

    # 先取り(消す前に残す)と書き写しで同じ書き方になり、二重に入らない
    slot = night.slots_on(date).find_by!(start_time: Time.zone.parse("02:00"))
    ScheduleRecorder.preserve!(night.schedule_slots.where(id: slot.id))
    assert recorder.record!(date)
    records = ScheduleRecord.where(work_date: date, group_name: "夜勤班")
    assert_equal night.slots_on(date).count, records.count
    assert_equal 1, records.where(start_time: "翌02:00", staff_name: slot.staff.name).count
  end

  test "例外配置は翌日の印つきで時刻を突き合わせる(翌02:00 の例外は、その日の 02:00 には当てない)" do
    all_day = group("24時間班", "00:00", "00:00", type: "single_post")
    post = active_post("終日ゲート")
    all_day.post_ids = [ post.id ]
    worker = staff("終日1")
    all_day.set_staffs_on!(@date, [ worker.id, staff("終日2").id ])
    assert RotationScheduleGenerator.new(all_day, date: @date).call
    first = all_day.slots_on(@date).find_by!(staff: worker, start_time: Time.zone.parse("02:00"))
    all_day.schedule_overrides.create!(staff: worker, work_date: @date, start_time: first.start_time, next_day: !first.next_day,
                                       slot_type: first.rest? ? :duty : :rest, post: (post if first.rest?))

    assert RotationScheduleGenerator.new(all_day, date: @date).call
    assert_equal first.slot_type, all_day.slots_on(@date).find_by!(staff: worker, start_time: first.start_time).slot_type, "別の日の時刻の例外は当てない"
  end

  test "例外配置は、同じ人・同じ時刻でも日付が違えば両方入れられる" do
    day = group("昼班", "08:00", "17:00", type: "single_post")
    worker = staff("例外の人")
    day.schedule_overrides.create!(staff: worker, work_date: @date, start_time: Time.zone.parse("10:00"), slot_type: :rest)

    assert day.schedule_overrides.create(staff: worker, work_date: @date + 1, start_time: Time.zone.parse("10:00"), slot_type: :rest).persisted?
    assert_not day.schedule_overrides.build(staff: worker, work_date: @date, start_time: Time.zone.parse("10:00"), slot_type: :rest).valid?
  end

  # --- 前後の日との重なり ---

  test "9:00〜翌9:00 の人を次の日の 8:00 始まりの班にも入れると、次の日の時間割で重なりを知らせる(作るのは止めない)" do
    full = group("当務班", "09:00", "09:00", type: "single_post")
    morning = group("朝班", "08:00", "12:00", type: "single_post")
    worker = staff("当務の人")
    record_slot(full, worker, "08:00", "09:00", date: @date, next_day: true)
    record_slot(morning, worker, "08:00", "09:00", date: @date + 1)
    record_slot(morning, worker, "10:00", "11:00", date: @date + 1)

    warnings = CrossDayOverlap.warnings(morning, @date + 1)
    assert_equal [ "当務の人さんは、前の日（#{@date.month}月#{@date.day}日）の時間割（翌08:00〜翌09:00）と時間が重なっています。" ], warnings
    assert_equal 1, CrossDayOverlap.warnings(full, @date).size, "当務の班の側でも、次の日との重なりを知らせる"
    assert_empty CrossDayOverlap.warnings(morning, @date + 2)
  end

  # --- いま動いている夜勤 ---

  test "いま動いている夜勤: 前の日に夜勤の班が動いていて、翌朝の終業前なら前の日。終業を過ぎたら無い" do
    night = group("夜勤班", "22:00", "06:00", type: "single_post")
    night.add_staff_on!(Date.new(2026, 11, 13), staff("夜勤の人"))

    assert_equal [ Date.new(2026, 11, 13), Time.zone.local(2026, 11, 14, 6, 0) ], RotationGroup.running_night_shift(Time.zone.local(2026, 11, 14, 2, 0))
    assert_nil RotationGroup.running_night_shift(Time.zone.local(2026, 11, 14, 6, 0))
    assert_nil RotationGroup.running_night_shift(Time.zone.local(2026, 11, 13, 23, 0)), "始まった日の夜はその日のまま"
  end

  test "いま動いている夜勤: 日をまたぐ班があっても、前の日にその班のコマもメンバーも無ければ今日のまま" do
    group("当務班", "09:00", "09:00", type: "single_post")
    group("日勤班", "08:00", "17:00", type: "single_post")

    assert_nil RotationGroup.running_night_shift(Time.zone.local(2026, 11, 14, 7, 30))
  end
end
