require "test_helper"
require "minitest/mock"

class ScheduleRecorderTest < ActiveSupport::TestCase
  include RecordTestHelper

  setup do
    @date = Date.current - 3
    @group = record_group("記録A班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "S001")
    @tanaka = Staff.create!(name: "田中", employee_number: "S002")
    record_slot(@group, @suzuki, "10:00", "11:00", date: @date, post: @gate)
    record_slot(@group, @tanaka, "10:00", "11:00", date: @date, type: :rest)
    record_slot(@group, @tanaka, "11:00", "12:00", date: @date, type: :standby)
    @recorder = ScheduleRecorder.new(sites(:one))
  end

  def after_work = at_time(@date, "17:30")

  test "書き写した記録は、スタッフ名・社員番号・配置場所名・班名・時刻・種類を文字で持つ" do
    assert_equal 1, @recorder.record_due!(now: after_work)

    records = ScheduleRecord.where(work_date: @date).order(:start_time, :slot_type).to_a
    assert_equal 3, records.size
    duty = records.find(&:duty?)
    assert_equal [ "鈴木", "S001", "正面ゲート", "記録A班", "10:00", "11:00", "duty" ],
                 [ duty.staff_name, duty.employee_number, duty.post_name, duty.group_name, duty.start_time, duty.end_time, duty.slot_type ]
    rest = records.find { |r| r.slot_type == "rest" }
    assert_equal [ "田中", nil, "休憩（記録A班）" ], [ rest.staff_name, rest.post_name, rest.place_label ]
    assert records.any? { |r| r.slot_type == "standby" && r.start_time == "11:00" }
    assert_equal 3, ScheduleRecordDay.find_by!(work_date: @date).records_count
  end

  test "同じ日は二度書き写さない" do
    @recorder.record_due!(now: after_work)
    assert_equal 0, @recorder.record_due!(now: after_work + 1.hour)
    assert_not @recorder.record!(@date)
    assert_equal 1, ScheduleRecordDay.where(work_date: @date).count
    assert_equal 3, ScheduleRecord.where(work_date: @date).count
  end

  test "元のスタッフや配置場所を消しても、記録は残る" do
    @recorder.record_due!(now: after_work)
    @suzuki.destroy_from_roster!(reason: "retired")
    @gate.destroy!

    duty = ScheduleRecord.find_by!(work_date: @date, slot_type: "duty")
    assert_equal [ "鈴木", "正面ゲート" ], [ duty.staff_name, duty.post_name ]
  end

  test "書き写したあとで時間割を作り直しても、記録は変わらない" do
    @recorder.record_due!(now: after_work)
    @group.slots_on(@date).delete_all
    record_slot(@group, @tanaka, "10:00", "11:00", date: @date, post: @gate)
    @recorder.record_due!(now: after_work + 1.day)

    duty = ScheduleRecord.where(work_date: @date, slot_type: "duty").to_a
    assert_equal [ "鈴木" ], duty.map(&:staff_name)
    assert_raises(ActiveRecord::ReadOnlyRecord) { duty.first.update!(staff_name: "田中") }
  end

  test "まだ記録の無い過去の日は、時間割が残っていれば一緒に書き写す" do
    older = Date.current - 40
    record_slot(@group, @tanaka, "09:00", "10:00", date: older, post: @gate)

    assert_equal 2, @recorder.record_due!(now: after_work)
    assert_equal "田中", ScheduleRecord.find_by!(work_date: older).staff_name
  end

  test "記録は現場ごとに分かれる" do
    other_site = sites(:two)
    Current.set(site: other_site) do
      group = record_group("別の現場の班")
      record_slot(group, Staff.create!(name: "別現場の人"), "10:00", "11:00", date: @date, type: :rest)
    end

    travel_to(after_work + 1.day) { ScheduleRecorder.record_all! }

    assert_equal %w[鈴木 田中 田中].sort, ScheduleRecord.unscoped.where(site: sites(:one), work_date: @date).pluck(:staff_name).sort
    assert_equal [ "別現場の人" ], ScheduleRecord.unscoped.where(site: other_site, work_date: @date).pluck(:staff_name)
    Current.set(site: other_site) { assert_equal [ "別現場の人" ], ScheduleRecord.pluck(:staff_name) }
  end

  test "その日の終わりは班の終業のうち一番遅い時刻 + 30分で、そのあとに書き写す" do
    record_slot(record_group("遅番", start_at: "12:00", end_at: "19:00"), @suzuki, "18:00", "19:00", date: @date, post: @gate)

    assert_equal at_time(@date, "19:30"), @recorder.recordable_at(@date)
    assert_equal 0, @recorder.record_due!(now: at_time(@date, "19:29"))
    assert_not ScheduleRecordDay.exists?(work_date: @date)
    assert_equal 1, @recorder.record_due!(now: at_time(@date, "19:30"))
  end

  test "勤務が終わる前は書き写さない" do
    today = Date.current
    record_slot(@group, @suzuki, "10:00", "11:00", date: today, post: @gate)

    @recorder.record_due!(now: at_time(today, "16:59"))
    assert_not ScheduleRecordDay.exists?(work_date: today)
  end

  test "終業が始業より早い班は夜勤として、翌日の終業 + 30分に書き写す" do
    night_date = Date.current - 2
    night = record_group("夜勤班", start_at: "22:00", end_at: "06:00")
    record_slot(night, @suzuki, "22:00", "23:00", date: night_date, post: @gate)

    assert_equal at_time(night_date + 1, "06:30"), @recorder.recordable_at(night_date)
    @recorder.record_due!(now: at_time(night_date + 1, "06:00"))
    assert_not ScheduleRecordDay.exists?(work_date: night_date)
    @recorder.record_due!(now: at_time(night_date + 1, "06:30"))
    assert ScheduleRecordDay.exists?(work_date: night_date)
  end

  test "終業の時刻が分からない日は、翌朝6時を書き写す時刻にする" do
    no_group_date = Date.current - 10
    assert_equal at_time(no_group_date + 1, "06:00"), @recorder.recordable_at(no_group_date)
  end

  test "コマの終わりが班の終業より遅ければ、コマの終わり + 30分まで書き写さない(終業をあとから早めても)" do
    record_slot(@group, @suzuki, "18:00", "19:00", date: @date, post: @gate)

    assert_equal at_time(@date, "19:30"), @recorder.recordable_at(@date)
    @recorder.record_due!(now: at_time(@date, "18:00"))
    assert_not ScheduleRecordDay.exists?(work_date: @date)
  end

  test "1つの現場で失敗しても、ほかの現場は書き写し、失敗は知らせる" do
    Current.set(site: sites(:two)) do
      record_slot(record_group("現場2の班"), Staff.create!(name: "現場2の人"), "10:00", "11:00", date: @date, type: :rest)
    end
    real_new = ScheduleRecorder.method(:new)
    broken = Object.new
    def broken.record_due!(**) = raise("こわれた")
    fake_new = ->(site) { site == sites(:one) ? broken : real_new.call(site) }

    ScheduleRecorder.stub(:new, fake_new) do
      assert_error_reported(RuntimeError) { ScheduleRecorder.record_all!(now: after_work + 1.day) }
    end
    assert ScheduleRecordDay.unscoped.exists?(site: sites(:two), work_date: @date)
    assert_not ScheduleRecordDay.unscoped.exists?(site: sites(:one), work_date: @date)
  end

  test "同時に書き写そうとしても、同じ日は1つしか残らない" do
    @recorder.record!(@date)
    @recorder.stub(:recorded?, false) do
      assert_not @recorder.record!(@date)
    end
    assert_equal 1, ScheduleRecordDay.where(work_date: @date).count
    assert_equal 3, ScheduleRecord.where(work_date: @date).count
  end

  # ---- 消す前の先取り ----

  def record_today!
    ScheduleRecorder.new(sites(:one)).record_due!(now: at_time(Date.current, "17:30") + 1.day)
  end

  def today_gate_slot!
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
  end

  test "今日の10時に正面ゲートにいた人は、15時に正面ゲートを消しても、その日の記録に残る" do
    today_gate_slot!
    travel_to(at_time(Date.current, "15:00")) { @gate.destroy! }
    assert_not ScheduleSlot.exists?(work_date: Date.current, staff: @suzuki)

    record_today!
    rec = ScheduleRecord.find_by!(work_date: Date.current, staff_name: "鈴木")
    assert_equal [ "正面ゲート", "10:00", true ], [ rec.post_name, rec.start_time, rec.early ]
    assert_equal ScheduleRecordDay.find_by!(work_date: Date.current), rec.schedule_record_day
  end

  test "スタッフを名簿から消しても、まだ記録になっていない今日の分はその日の記録に残る" do
    today_gate_slot!
    @suzuki.destroy_from_roster!(reason: "retired")

    record_today!
    assert_equal [ "正面ゲート" ], ScheduleRecord.where(work_date: Date.current, staff_name: "鈴木").pluck(:post_name)
  end

  test "班を消しても、まだ記録になっていない日の分はその日の記録に残る" do
    today_gate_slot!
    @group.destroy!

    record_today!
    assert_equal [ "記録A班" ], ScheduleRecord.where(work_date: Date.current, staff_name: "鈴木").pluck(:group_name)
  end

  test "配置場所を交代なしの配置に変えて班から外したときも、消えるコマを先に残す" do
    today_gate_slot!
    @group.post_ids = [ @gate.id ]
    @gate.update!(rotation_type: "fixed")
    Current.set(work_date: Date.current) { PostGroupMembership.sync!(@gate) }
    assert_not ScheduleSlot.exists?(work_date: Date.current, post: @gate)

    record_today!
    assert ScheduleRecord.exists?(work_date: Date.current, staff_name: "鈴木", post_name: "正面ゲート")
  end

  test "先に残したコマが時間割にも残っていれば、書き写すときに二重にしない" do
    today_gate_slot!
    ScheduleRecorder.preserve!(ScheduleSlot.where(work_date: Date.current, staff: @suzuki))

    record_today!
    assert_equal 1, ScheduleRecord.where(work_date: Date.current, staff_name: "鈴木").count
    assert_equal ScheduleRecord.where(work_date: Date.current).count, ScheduleRecordDay.find_by!(work_date: Date.current).records_count
  end

  test "書き写し済みの日と未来の日は、消しても先取りしない" do
    @recorder.record!(@date)
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current + 1, post: @gate)
    @gate.destroy!

    assert_equal 0, ScheduleRecord.where(early: true).count
    assert_equal 3, ScheduleRecord.where(work_date: @date).count
  end

  test "現場を消すと、その現場の記録も先取りも残らない" do
    site = sites(:two)
    Current.set(site:) do
      group = record_group("消す現場の班")
      record_slot(group, Staff.create!(name: "消す現場の人"), "10:00", "11:00", date: @date, type: :rest)
      ScheduleRecorder.new(site).record!(@date)
      DayNote.create!(work_date: @date, body: "消す現場のメモ")
      ScheduleChangeLog.create!(work_date: @date, summary: "消す現場の変更")
      record_slot(group, Staff.unscoped.find_by!(name: "消す現場の人"), "10:00", "11:00", date: Date.current, type: :rest)
    end

    site.destroy_with_data!
    assert_equal 0, ScheduleRecord.unscoped.where(site_id: site.id).count
    assert_equal 0, ScheduleRecordDay.unscoped.where(site_id: site.id).count
    assert_equal 0, DayNote.unscoped.where(site_id: site.id).count
    assert_equal 0, ScheduleChangeLog.unscoped.where(site_id: site.id).count
  end
end
