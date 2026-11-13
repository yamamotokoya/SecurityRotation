# 時間割の記録のテストで使う、班・配置場所・コマを作る手助け(今の現場に作る)
module RecordTestHelper
  def record_group(name, start_at: "08:00", end_at: "17:00")
    RotationGroup.create!(name:, rotation_type: "single_post", start_time: Time.zone.parse(start_at),
                          end_time: Time.zone.parse(end_at), slot_duration_minutes: 60)
  end

  # next_day: 夜勤の翌日のコマ(始まりが翌日の時刻)
  def record_slot(group, staff, from, to, date:, post: nil, type: :duty, next_day: false)
    group.schedule_slots.create!(staff:, post:, start_time: Time.zone.parse(from), end_time: Time.zone.parse(to),
                                 slot_type: type, work_date: date, next_day:)
  end

  def at_time(date, clock)
    hour, min = clock.split(":").map(&:to_i)
    Time.zone.local(date.year, date.month, date.day, hour, min)
  end
end
