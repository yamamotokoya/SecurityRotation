require "test_helper"

# 勤務を分けた現場(SiteShift の先頭。2026-12-11)。勤務を「1日の中の小さな現場」として、1日分の処理を勤務ごとに回す
class SplitShiftsTest < ActiveSupport::TestCase
  setup do
    @day = Date.current + 10
    Current.work_date = @day
    Site.update_all(shared_relief: true)
    @site = sites(:one).reload
    Current.site = @site
    @site.update!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    @early = SiteShift.create!(start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("15:00"), position: 0)
    @late = SiteShift.create!(start_time: Time.zone.parse("14:00"), end_time: Time.zone.parse("23:00"), position: 1)
    # 分ける前からある元のローテーション(順番・交代の間隔は写しにそろう)
    RotationGroup.create!(name: "東まわり", rotation_type: "multi_post", start_time: Time.zone.parse("06:00"),
                          end_time: Time.zone.parse("23:00"), slot_duration_minutes: 60, site_shift: nil)
    RotationGroup.create!(name: "搬入口", rotation_type: "single_post", start_time: Time.zone.parse("06:00"),
                          end_time: Time.zone.parse("23:00"), slot_duration_minutes: 60, site_shift: nil)
    @gate = Post.create!(name: "正門", rotation_type: "multi_post", rotation_group_code: "東まわり", base_post: true)
    @east = Post.create!(name: "東口", rotation_type: "multi_post", rotation_group_code: "東まわり", base_post: true)
    @dock = Post.create!(name: "搬入口", rotation_type: "single_post", base_post: true)
    @early_staffs = %w[早川 早田 早見 早瀬].map { |name| attend(name, @early) }
    @late_staffs = %w[遅野 遅沢 遅塚 遅林].map { |name| attend(name, @late) }
  end

  def attend(name, shift, day = @day)
    Staff.create!(name:, staff_type: "アルバイト").tap { |staff| assert staff.attend_on!(day, shift) }
  end

  def build! = DailyPlanBuilder.new(date: @day).call

  def copies(shift) = RotationGroup.unscoped.where(site_id: @site.id, site_shift_id: shift.id)

  def staff_ids_in(shift) = ScheduleSlot.unscoped.where(rotation_group_id: copies(shift).select(:id), work_date: @day).distinct.pluck(:staff_id)

  def free_plan! = Current.organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)

  test "分けた現場では、勤務ごとに配置と時間割を作り、早番の人は遅番のローテーションに入らない" do
    result = build!

    assert_equal :created, result.status
    assert_equal [ @early, @late ], result.shift_results.map(&:shift)
    assert result.shift_results.all? { |r| r.status == :created }
    assert_equal @early_staffs.map(&:id).sort, staff_ids_in(@early).sort
    assert_equal @late_staffs.map(&:id).sort, staff_ids_in(@late).sort
    assert_includes copies(@early).pluck(:name), "東まわり"
    assert_includes copies(@early).pluck(:name), "搬入口"
    assert_empty RotationGroupStaff.unscoped.where(rotation_group_id: copies(@late).select(:id), staff_id: @early_staffs.map(&:id))
  end

  test "名札の配置は勤務ごとの行、共有リンク・必要を決めた印は日の行" do
    build!
    early_row = Current.set(site_shift: @early) { WorkDay.for(@day) }
    late_row = Current.set(site_shift: @late) { WorkDay.for(@day) }

    placed = ->(row) { (row.assignments.values.flatten + row.unassigned_staff_ids + row.standby_groups.values.flatten).uniq.sort }
    assert_equal @early_staffs.map(&:id).sort, placed.(early_row)
    assert_equal @late_staffs.map(&:id).sort, placed.(late_row)
    day_row = WorkDay.day_row(@day)
    assert_nil day_row.site_shift_id
    assert day_row.posts_decided?
    assert_equal day_row, WorkDay.for(@day), "勤務が決まっていなければ日の行"
  end

  test "勤務の写しは、勤務の時刻で時間割を作る(現場の始業・終業まで広げない)。交代の間隔は元とそろう" do
    build!
    copy = copies(@early).find_by(name: "東まわり")

    assert_equal "06:00〜15:00", copy.hours_label
    assert_equal [ 6 * 60, 15 * 60 ], copy.schedule_window(@day)
    assert_equal 60, copy.slot_duration_minutes
    late_times = ScheduleSlot.unscoped.where(rotation_group_id: copies(@late).select(:id), work_date: @day).map { |s| s.start_time.strftime("%H:%M") }
    assert_equal "14:00", late_times.min
    assert_operator late_times.max, :<, "23:00"
  end

  def origin(name = "東まわり") = RotationGroup.unscoped.find_by!(site_id: @site.id, site_shift_id: nil, name:)
  def copy_of(shift, name = "東まわり") = copies(shift).find_by!(name:)
  def rest_first = [ { "type" => "rest" }, { "type" => "post", "post_id" => @gate.id }, { "type" => "post", "post_id" => @east.id } ]

  test "ローテーションの交代の間隔・ローテーション順は勤務ごと: 遅番を変えても早番と元は変わらない" do
    build!
    copy_of(@late).update!(slot_duration_minutes: 40, sequence_items: rest_first)

    assert_equal 40, copy_of(@late).slot_duration_minutes
    assert_equal rest_first, copy_of(@late).sequence_items
    assert_equal 60, copy_of(@early).slot_duration_minutes
    assert_equal 60, origin.slot_duration_minutes
    assert_not_equal rest_first, copy_of(@early).sequence_items
  end

  test "ローテーションの名前と基本の印は、今までどおり全部の勤務にそろう" do
    build!
    copy_of(@late).update!(base_rotation: true)
    assert_equal [ true ], RotationGroup.unscoped.where(site_id: @site.id, name: "東まわり").distinct.pluck(:base_rotation)
  end

  test "交代ありの配置の交代の間隔は、勤務ごとにせず全部の勤務にそろう" do
    build!
    copy_of(@late, "搬入口").update!(slot_duration_minutes: 20)
    assert_equal [ 20 ], RotationGroup.unscoped.where(site_id: @site.id, name: "搬入口").distinct.pluck(:slot_duration_minutes)
  end

  test "あとから足した勤務の写しは、最初の勤務(早番)の値で始まる" do
    build!
    copy_of(@early).update!(slot_duration_minutes: 45, sequence_items: rest_first)
    copy_of(@late).update!(slot_duration_minutes: 20)
    evening = SiteShift.create!(start_time: Time.zone.parse("18:00"), end_time: Time.zone.parse("23:00"), position: 2)

    copy = Current.set(site_shift: evening) { RotationGroup.for_post!(@gate) }

    assert_equal evening.id, copy.site_shift_id
    assert_equal 45, copy.slot_duration_minutes
    assert_equal rest_first, copy.sequence_items
  end

  test "早番と同じにすると、交代の間隔・ローテーション順・交代時間の例外ルールが遅番に写る" do
    build!
    early = copy_of(@early)
    early.update!(slot_duration_minutes: 45, sequence_items: rest_first)
    early.rotation_group_time_rules.create!(start_time: Time.zone.parse("12:00"), end_time: Time.zone.parse("12:30"), slot_duration_minutes: 30)
    late = copy_of(@late)
    late.update!(slot_duration_minutes: 20)
    late.rotation_group_time_rules.create!(start_time: Time.zone.parse("16:00"), end_time: Time.zone.parse("16:10"), slot_duration_minutes: 10)

    early.copy_shift!(from: @early, to: @late)

    late = copy_of(@late)
    assert_equal 45, late.slot_duration_minutes
    assert_equal rest_first, late.sequence_items
    assert_equal [ [ "12:00", 30 ] ], late.rotation_group_time_rules.map { |rule| [ rule.start_time.strftime("%H:%M"), rule.slot_duration_minutes ] }
    assert_equal "14:00〜23:00", late.hours_label, "時刻は勤務の時刻のまま"
    assert_equal 1, early.reload.rotation_group_time_rules.count, "早番の例外ルールはそのまま"
  end

  test "勤務の分け方をやめると、最初の勤務(早番)の交代の間隔・ローテーション順・例外ルールが残る" do
    build!
    early = copy_of(@early)
    early.update!(slot_duration_minutes: 45, sequence_items: rest_first)
    early.rotation_group_time_rules.create!(start_time: Time.zone.parse("12:00"), end_time: Time.zone.parse("12:30"), slot_duration_minutes: 30)
    copy_of(@late).update!(slot_duration_minutes: 20)

    @site.unsplit!

    assert_empty RotationGroup.unscoped.where(site_id: @site.id).where.not(site_shift_id: nil)
    assert_equal 45, origin.slot_duration_minutes
    assert_equal rest_first, origin.sequence_items
    assert_equal [ [ "12:00", 30 ] ], origin.rotation_group_time_rules.map { |rule| [ rule.start_time.strftime("%H:%M"), rule.slot_duration_minutes ] }
  end

  test "勤務の分け方をやめるとき、元の無いローテーションは早番の写しの値で元を作る" do
    Current.set(site_shift: @early) do
      RotationGroup.create!(name: "北まわり", rotation_type: "multi_post", slot_duration_minutes: 35)
    end

    @site.unsplit!

    assert_equal 35, origin("北まわり").slot_duration_minutes
  end

  test "勤務の写しは「ほかのローテーション」と見ない: 元の名前を変えて保存でき、写しの名前もそろう" do
    build!
    original = RotationGroup.unscoped.find_by(site_id: @site.id, site_shift_id: nil, name: "東まわり")
    assert original.valid?, original.errors.full_messages.join
    original.update!(name: "西まわり")
    assert_equal [ "西まわり" ], RotationGroup.unscoped.where(site_id: @site.id, id: copies(@early).ids + [ original.id ]).where(rotation_type: "multi_post").distinct.pluck(:name)
    other = RotationGroup.new(name: "西まわり", rotation_type: "multi_post")
    assert_not other.valid?, "同じ名前の別のローテーションは今までどおり作れない"
  end

  test "勤務が1つだけの現場は分けていない現場と同じに、1日分を1回で作る" do
    @late.destroy!
    result = build!
    assert_equal :created, result.status
    assert_nil result.shift_results
    assert_empty RotationGroup.unscoped.where(site_id: @site.id).where.not(site_shift_id: nil)
  end

  test "一日中の配置場所は両方の勤務に出て、受付 8:00〜20:00 は夜勤には出ない" do
    reception = Post.create!(name: "受付", rotation_type: "single_post", base_post: true, need_start: "08:00", need_end: "20:00")
    night = SiteShift.create!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"), position: 2)

    early_posts = Current.set(site_shift: @early) { Post.active_on(@day).ids }
    night_posts = Current.set(site_shift: night) { Post.active_on(@day).ids }
    assert_includes early_posts, reception.id
    assert_includes night_posts, @gate.id
    assert_not_includes night_posts, reception.id
    assert_includes Post.active_on(@day).ids, reception.id, "勤務が決まっていなければ1日分"
  end

  test "「◯人足りない」は勤務ごとに、その勤務の時間で数える" do
    Staff.attending_on(@day, shift: @late).first(2).each { |staff| staff.attend_on!(@day, @late, on: false) }

    result = build!
    early, late = result.shift_results
    assert_nil early.shortage
    assert_equal({ required: 3, attending: 2, short: 1 }, late.shortage)
    assert_nil result.shortage, "1日の合計では数えない(勤務ごとに見る)"
  end

  test "人か配置場所が無い勤務は飛ばし、ほかの勤務は作る" do
    @late_staffs.each { |staff| staff.attend_on!(@day, @late, on: false) }

    result = build!
    assert_equal :created, result.status
    assert_equal [ :created, :missing ], result.shift_results.map(&:status)
    assert_equal [ :staffs ], result.shift_results.last.missing
  end

  test "資格は勤務ごと: 早番の資格者は、遅番の資格が要る配置場所には入らない" do
    license = Qualification.create!(name: "防災センター要員")
    @dock.post_qualification_requirements.create!(qualification: license, required_count: 1)
    holder = @early_staffs.first
    holder.staff_qualifications.create!(qualification: license)

    build!
    late_dock = ScheduleSlot.unscoped.where(rotation_group_id: copies(@late).select(:id), work_date: @day, post_id: @dock.id)
    assert late_dock.exists?
    assert_not late_dock.exists?(staff_id: holder.id)
    early_dock = ScheduleSlot.unscoped.where(rotation_group_id: copies(@early).select(:id), work_date: @day, post_id: @dock.id)
    assert early_dock.exists?(staff_id: holder.id), "早番の中では資格者が入る"
  end

  test "NGペアは勤務の中で見る: 別々の勤務の2人は、同じ配置場所にどちらも入れる" do
    a, b = @early_staffs.first, @late_staffs.first
    NgPair.create!(staff: a, ng_staff: b)
    c, d = @early_staffs.second, @early_staffs.third
    NgPair.create!(staff: c, ng_staff: d)

    build!
    duty = ScheduleSlot.unscoped.where(work_date: @day, slot_type: :duty).to_a
    assert duty.any? { |slot| slot.staff_id == a.id } && duty.any? { |slot| slot.staff_id == b.id }
    together = duty.select { |slot| slot.staff_id == c.id }.any? do |slot|
      duty.any? { |other| other.staff_id == d.id && other.post_id == slot.post_id && other.start_time == slot.start_time }
    end
    assert_not together, "同じ勤務のNGペアは、同じ時間に同じ配置場所に入らない"
  end

  test "休憩回しは勤務をまたがない。共有の記録は勤務ごとに日の行に並び、片方を作り直してもほかの勤務の記録は残る" do
    build!
    records = SharedReliefScheduler.shared_records(@site.id, @day)
    assert_equal 2, records.size
    early_ids = copies(@early).ids
    late_ids = copies(@late).ids
    assert(records.all? { |record| (record["group_ids"] - early_ids).empty? || (record["group_ids"] - late_ids).empty? })
    early_record = records.find { |record| (record["group_ids"] - early_ids).empty? }
    assert (early_record["reliever_ids"] - @early_staffs.map(&:id)).empty?, "早番の休憩回しは早番の人だけ"

    Current.set(site_shift: @late) do
      work_day = WorkDay.for(@day)
      RotationScheduleGenerator.call_grouped_by_code(date: @day, assignments: work_day.assignments, standby: work_day.standby_groups)
    end
    after = SharedReliefScheduler.shared_records(@site.id, @day)
    assert_includes after, early_record
    assert_equal 2, after.size
  end

  test "同じ時間に二重に入らない: どの人も、ある時刻に入るコマは1つだけ" do
    build!
    slots = ScheduleSlot.unscoped.where(work_date: @day).to_a
    double = slots.group_by { |slot| [ slot.staff_id, slot.start_time ] }.select { |_, list| list.size > 1 }
    assert_empty double
  end

  test "出勤の上限は1日の合計で数える: 早番6人＋遅番5人＝11人なら無料のプランでは止まる" do
    free_plan!
    2.times { |i| attend("早番の応援#{i}", @early) }
    attend("遅番の応援", @late)
    assert_equal 11, AttendanceLimit.new(@day).attending_count

    result = build!
    assert_equal :limit_exceeded, result.status
    assert_not ScheduleSlot.unscoped.where(work_date: @day).exists?
  end

  test "2つの勤務に入る同じ人は1人と数える(上限・評価の日数)" do
    free_plan!
    @early.update!(end_time: Time.zone.parse("14:00"))
    both = @early_staffs.first
    assert both.attend_on!(@day, @late)
    2.times { |i| attend("早番の応援#{i}", @early) }
    assert_equal 10, AttendanceLimit.new(@day).attending_count
    assert_equal 2, WorkHistory.where(staff: both, work_date: @day).count

    assert_equal :created, build!.status
    assert_equal 1, ScoreBook.new([ both ], @day + 1).grade(both).days
  end

  test "もう出勤している人は、上限でもほかの勤務に付けられる" do
    free_plan!
    2.times { |i| attend("応援#{i}", @early) }
    limit = AttendanceLimit.new(@day)
    assert_not limit.allows_adding?
    assert limit.allows_staff?(@early_staffs.first)
    assert_not limit.allows_staff?(Staff.create!(name: "新しい人"))
  end

  test "時間が重なる2つの勤務には同じ人を入れない" do
    staff = @early_staffs.first
    assert_not staff.attend_on!(@day, @late)
    assert_match "早番（06:00〜15:00）に出勤になっています", staff.errors[:base].first
    assert_not WorkHistory.exists?(staff:, work_date: @day, site_shift: @late)
  end

  test "前の日の夜勤と、日をまたいで重なる早番にも同じ人を入れない" do
    @late.destroy!
    night = SiteShift.create!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("07:00"), position: 1)
    staff = Staff.create!(name: "夜川")
    assert staff.attend_on!(@day - 1, night)
    assert_not staff.attend_on!(@day, @early)
    assert_match "前の日の夜勤", staff.errors[:base].first
  end

  test "1日の勤務の合計が13時間を超える人を返す(止めない)" do
    @early.update!(end_time: Time.zone.parse("14:00"))
    both = @early_staffs.first
    both.attend_on!(@day, @late)
    assert_equal({ both => 17 * 60 }, Staff.long_shift_hours_on(@day))
  end

  test "分ける前に付けた勤務の無い出勤は、勤務を選ぶとその勤務の出勤になる" do
    staff = Staff.create!(name: "前川")
    staff.work_histories.create!(work_date: @day)
    assert staff.attend_on!(@day, @early)
    assert_equal [ @early.id ], WorkHistory.where(staff:, work_date: @day).pluck(:site_shift_id)
  end

  test "勤務の出勤を外すと、その勤務のその日のメンバー・名札から外し、時間割が前の配置のままの印を付ける" do
    build!
    leaver = @late_staffs.first
    assert leaver.attend_on!(@day, @late, on: false)

    assert_not Staff.attending_on(@day, shift: @late).exists?(leaver.id)
    assert_not RotationGroupStaff.unscoped.where(rotation_group_id: copies(@late).select(:id), staff_id: leaver.id).exists?
    assert_not ScheduleSlot.unscoped.where(staff_id: leaver.id, work_date: @day).exists?
    late_row = Current.set(site_shift: @late) { WorkDay.for(@day) }
    assert late_row.schedule_outdated?
    assert_not_includes late_row.assignments.values.flatten, leaver.id
    early_row = Current.set(site_shift: @early) { WorkDay.for(@day) }
    assert_not early_row.schedule_outdated?, "ほかの勤務の行には付けない"
  end

  test "夜勤の時間割は始まった日の分として作る" do
    @late.destroy!
    night = SiteShift.create!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"), position: 1)
    night_staffs = %w[夜田 夜野 夜木 夜森].map { |name| attend(name, night) }

    result = build!
    assert_equal :created, result.status
    slots = ScheduleSlot.unscoped.where(rotation_group_id: copies(night).select(:id))
    assert_equal [ @day ], slots.distinct.pluck(:work_date)
    assert slots.where(next_day: true).exists?, "0時より後のコマは翌日の印"
    assert_equal night_staffs.map(&:id).sort, slots.distinct.pluck(:staff_id).sort
  end

  test "いま動いている夜勤は、今の勤務が早番でも全部の勤務で見る" do
    @late.destroy!
    night = SiteShift.create!(start_time: Time.zone.parse("22:00"), end_time: Time.zone.parse("06:00"), position: 1)
    yesterday = Date.current - 1
    group = Current.set(site_shift: night) { RotationGroup.for_post!(@dock) }
    group.add_staff_on!(yesterday, @early_staffs.first)
    now = Date.current.then { |day| Time.zone.local(day.year, day.month, day.day, 3) }

    assert_equal yesterday, Current.set(site_shift: @early) { RotationGroup.running_night_shift(now)&.first }
  end

  test "記録には「早番・東まわり」の形で残し、勤務を消しても記録は残る" do
    today = Date.current
    @early_staffs.each { |staff| staff.attend_on!(today, @early) }
    Current.set(site_shift: @early, work_date: today) { DailyPlanBuilder.new(date: today).call }
    assert ScheduleSlot.unscoped.where(rotation_group_id: copies(@early).select(:id), work_date: today).exists?

    @early.destroy!
    assert_empty copies(@early).where.not(id: nil).to_a
    names = ScheduleRecord.where(work_date: today).distinct.pluck(:group_name)
    assert_includes names, "早番・東まわり"
    assert_equal @early_staffs.size, WorkHistory.where(work_date: today, staff_id: @early_staffs.map(&:id), site_shift_id: nil).count,
                 "出勤は勤務を空にして残す"
  end

  test "勤務を全部消して戻すと、写しを消し、出勤は勤務の無い出勤として1人1行で残る" do
    @early.update!(end_time: Time.zone.parse("14:00"))
    both = @early_staffs.first
    both.attend_on!(@day, @late)
    build!

    @early.destroy!
    assert_not @site.split_shifts?
    assert_empty RotationGroup.unscoped.where(site_id: @site.id).where.not(site_shift_id: nil)
    assert_equal 1, WorkHistory.where(staff: both, work_date: @day).count
    assert_equal [ nil ], WorkHistory.where(work_date: @day).distinct.pluck(:site_shift_id)
    assert_equal 8, Staff.attending_on(@day).count
    @late.destroy!
    assert_equal 8, Staff.attending_on(@day).count
  end

  test "勤務を分けた現場も、現場ごと消せる(勤務の行・写し・勤務も一緒に消える)" do
    build!
    Current.set(site_shift: @early) { @site.destroy_with_data! }
    assert_not Site.exists?(@site.id)
    assert_not SiteShift.unscoped.exists?(site_id: @site.id)
    assert_not WorkDay.unscoped.exists?(site_id: @site.id)
    assert_not RotationGroup.unscoped.exists?(site_id: @site.id)
  end

  test "使用中の現場をあとで分けたら、今日以降の勤務の無いローテーションの時間割を数えて消せる" do
    SiteShift.delete_all
    past = Date.current - 3
    build!
    assert ScheduleSlot.where(work_date: @day).exists?
    kept = ScheduleSlot.where(work_date: @day).first.dup.tap { |slot| slot.update!(work_date: past) }

    impact = @site.split_impact
    assert_includes impact[:dates], @day
    assert_not_includes impact[:dates], past
    assert_operator impact[:slots], :>=, ScheduleSlot.where(work_date: @day).count
    @site.clear_unsplit_schedules!
    assert_not ScheduleSlot.where(work_date: @day).exists?
    assert ScheduleSlot.exists?(kept.id), "済んだ日の時間割は残す"
  end

  test "昼に分けて今日の時間割を消しても、午前の分は記録に残し、時間割のマスの変更も片づける" do
    SiteShift.delete_all
    today = Date.current
    Current.work_date = today
    @early_staffs.each { |staff| staff.work_histories.find_or_create_by!(work_date: today) }
    Current.set(work_date: today) { DailyPlanBuilder.new(date: today).call }
    slot = ScheduleSlot.where(work_date: today, slot_type: :duty).first
    ScheduleOverride.create!(rotation_group_id: slot.rotation_group_id, staff_id: slot.staff_id, work_date: today,
                             start_time: slot.start_time, slot_type: :rest)

    @site.clear_unsplit_schedules!
    assert_not ScheduleSlot.where(work_date: today).exists?
    assert ScheduleRecord.where(work_date: today).exists?, "消す前に記録へ残す"
    assert_not ScheduleOverride.unscoped.where(work_date: today).exists?
  end

  test "同じ人・同じ日・同じ勤務の出勤は1行。二度押しで先に書かれていても、付けたことにして例外にしない" do
    staff = @early_staffs.first
    assert_raises(ActiveRecord::RecordNotUnique) { WorkHistory.insert!({ site_id: @site.id, staff_id: staff.id, work_date: @day, site_shift_id: @early.id }) }
    # 確かめたあとに、ほかの画面が同じ行を先に書いていた形(record_shift! は確かめずに書く)
    assert staff.send(:record_shift!, @day, @early)
    assert_equal 1, WorkHistory.where(staff:, work_date: @day, site_shift: @early).count

    plain = Staff.create!(name: "勤務なし")
    plain.work_histories.create!(work_date: @day)
    assert_raises(ActiveRecord::RecordNotUnique) { plain.work_histories.create!(work_date: @day) }
    assert plain.send(:record_shift!, @day, nil)
  end

  test "勤務の時刻を変えたら、時間割を作った日のその勤務の行に「時間割が前の配置のまま」の印を付ける(ほかの勤務・済んだ日には付けない)" do
    build!
    @early.update!(end_time: Time.zone.parse("14:30"))

    early_row = Current.set(site_shift: @early) { WorkDay.for(@day) }
    late_row = Current.set(site_shift: @late) { WorkDay.for(@day) }
    assert early_row.schedule_outdated?
    assert_not late_row.schedule_outdated?

    @late.update!(name: "遅い番")
    assert_not late_row.reload.schedule_outdated?, "名前だけ変えたときは付けない"
  end

  test "時刻を変えて、2つの勤務に入っている人が重なるようになったら知らせを返す" do
    @early.update!(end_time: Time.zone.parse("14:00"))
    both = @early_staffs.first
    assert both.attend_on!(@day, @late)
    assert_empty @site.shift_overlap_notices

    @early.update!(end_time: Time.zone.parse("15:00"))
    notices = @site.shift_overlap_notices
    assert_equal 1, notices.size
    assert_match "「早川」さん", notices.first
    assert_match "早番（06:00〜15:00）と遅番（14:00〜23:00）", notices.first
    assert_empty @site.shift_overlap_notices(from: @day + 1), "前の日付は見ない"
  end

  test "1つの勤務だけ作る(only_shift): ほかの勤務の配置・時間割には触らない。上限は1日の合計で見る" do
    build!
    late_slots = ScheduleSlot.unscoped.where(rotation_group_id: copies(@late).select(:id), work_date: @day).pluck(:id).sort
    late_row = Current.set(site_shift: @late) { WorkDay.for(@day) }
    late_row.update!(schedule_outdated: true)

    result = DailyPlanBuilder.new(date: @day, only_shift: @early).call
    assert_equal :created, result.status
    assert_equal [ @early ], result.shift_results.map(&:shift)
    assert_equal late_slots, ScheduleSlot.unscoped.where(rotation_group_id: copies(@late).select(:id), work_date: @day).pluck(:id).sort
    assert late_row.reload.schedule_outdated?, "遅番の行はそのまま"
    assert_equal @early_staffs.map(&:id).sort, staff_ids_in(@early).sort

    assert_equal :allocated, DailyPlanBuilder.new(date: @day, only_shift: @late).allocate.status

    free_plan!
    3.times { |i| attend("遅番の応援#{i}", @late) }
    assert_equal :limit_exceeded, DailyPlanBuilder.new(date: @day, only_shift: @early).call.status, "早番だけでも、1日の合計で上限を見る"
  end

  # 本番(2026-12-18 の時間割): 早番 09:30〜15:00・遅番 15:00〜20:00 の現場で、早番のタブを開いたままローテーションを作ったら、
  # 早番の写しにフォームの時刻(現場の始業・終業 09:30〜20:00)が入り、早番の人の時間割が 20:00 まで作られた
  test "早番のタブでローテーションを作っても・時刻を直しても、早番の写しは早番の時刻のまま(遅番の時間まで時間割を作らない)" do
    copy = Current.set(site_shift: @early) do
      RotationGroup.create!(name: "門", rotation_type: "multi_post", start_time: Time.zone.parse("06:00"),
                            end_time: Time.zone.parse("23:00"), slot_duration_minutes: 60)
    end
    assert_equal @early.id, copy.site_shift_id
    assert_equal "06:00〜15:00", copy.hours_label
    assert_equal [ 6 * 60, 15 * 60 ], copy.schedule_window(@day)

    copy.update!(end_time: Time.zone.parse("23:00"))
    assert_equal "06:00〜15:00", copy.reload.hours_label, "写しの時刻は勤務の時刻(勤務の時刻は勤務の画面で変える)"
  end

  test "前に現場の時刻で保存された早番の写しも、配置から時間割まで作れば早番の時刻で作る" do
    build!
    copy = copies(@early).find_by(name: "東まわり")
    copy.update_columns(end_time: WallClockTime.new.cast(Time.zone.parse("23:00")))

    build!
    assert_equal "06:00〜15:00", copy.reload.hours_label
    early_times = ScheduleSlot.unscoped.where(rotation_group_id: copies(@early).select(:id), work_date: @day).map { |s| s.end_time.strftime("%H:%M") }
    assert_equal "15:00", early_times.max, "早番の人の時間割は早番の終わりまで"
  end

  # 本番(2026-12-18): 交代ありの配置どうしで休憩回しを共有して作ったあと、その配置場所をローテーションにまとめ(交代ありの配置の写しは消える)、
  # 休憩回しを「ローテーションごと」にして早番を作り直したら、消えた写しの共有の記録が残り、早番の人が「全体の休憩回し」に出ていた
  test "共有していたローテーションが消えたあとに作り直すと、その共有の記録は残さない(早番の人が全体の休憩回しに出ない)" do
    [ @gate, @east ].each { |post| post.update!(rotation_type: "single_post", rotation_group_code: nil) }
    RotationGroup.unscoped.where(site_id: @site.id, name: "搬入口").update_all(slot_duration_minutes: RotationGroup::DEFAULT_SLOT_MINUTES)
    build!
    early_relievers = -> { SharedReliefScheduler.shared_reliever_ids(@site.id, @day) & @early_staffs.map(&:id).to_set }
    assert early_relievers.call.any?, "前提: 早番は交代ありの配置どうしで休憩回しを共有している"

    [ @gate, @east, @dock ].each do |post|
      post.update!(rotation_type: "multi_post", rotation_group_code: "東まわり")
      PostGroupMembership.sync!(post, date: @day)
    end
    assert_not copies(@early).exists?(name: %w[正門 東口 搬入口]), "前提: 交代ありの配置の写しは消えた"
    @site.update!(shared_relief: false)

    DailyPlanBuilder.new(date: @day, only_shift: @early).call
    assert_empty early_relievers.call
  end
  test "早番の写しだけがあるときに元を作っても、元は写しの交代の間隔・順番・基本の印で始まる(30分の既定にしない)" do
    Current.set(site_shift: @early) { RotationGroup.find_or_create_by!(name: "西まわり") { |g| g.assign_attributes(rotation_type: "multi_post", slot_duration_minutes: 40, base_rotation: true, rotation_sequence: [ { "type" => "rest" } ].to_json) } }
    west = Post.create!(name: "西口", rotation_type: "multi_post", rotation_group_code: "西まわり")

    origin = Current.set(site_shift: nil) { RotationGroup.for_post!(west) }

    assert_nil origin.site_shift_id
    assert_equal 40, origin.slot_duration_minutes
    assert origin.base_rotation?
    assert_equal [ { "type" => "rest" } ], origin.sequence_items
  end

  test "写しの無い勤務には、作るときに元の値で写しを作る(遅番を30分の既定で作らない)" do
    origin = RotationGroup.create!(name: "西まわり", rotation_type: "multi_post", slot_duration_minutes: 40, base_rotation: true, site_shift: nil,
                                   start_time: Time.zone.parse("06:00"), end_time: Time.zone.parse("23:00"))
    origin.ensure_shift_copies!

    [ @early, @late ].each do |shift|
      copy = copies(shift).find_by!(name: "西まわり")
      assert_equal 40, copy.slot_duration_minutes, "#{shift.name}の写し"
      assert copy.base_rotation?
      assert_equal shift.hours_label, copy.hours_label
    end
    origin.ensure_shift_copies!
    assert_equal 1, copies(@late).where(name: "西まわり").count, "2回呼んでも写しは1つ"
  end
end
