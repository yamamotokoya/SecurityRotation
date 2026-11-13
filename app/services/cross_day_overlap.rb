# 前の日・次の日の時間割と、同じ人の時間が重なっていないか(夜勤明けの朝など)。
# 例: 9:00〜翌9:00 の当務に入った人を、次の日の 8:00 始まりの班にも入れると、次の日の 8:00〜9:00 が重なる。
# 時間割を作るのは止めず、時間割の画面の知らせに出す。
# 応援のスタッフがほかの現場で入っているコマも重なりとして見るので、現場で絞らずに探す
# (スタッフは会社ごとなので、ほかの会社のコマは入らない。ほかの現場の班の名前は出さない)
class CrossDayOverlap
  DAY_WORDS = { -1 => "前の日", 1 => "次の日" }.freeze

  # slots: 読み込み済みのその日のこの班のコマ(時間割の画面ではすでに読んでいるので渡す)
  def self.warnings(group, date, slots: group.slots_on(date).includes(:staff).to_a)
    slots = slots.to_a
    return [] if slots.empty?

    others = ScheduleSlot.unscoped.where(work_date: [ date - 1, date + 1 ], staff_id: slots.map(&:staff_id).uniq).to_a
    return [] if others.empty?

    slots.group_by(&:staff).flat_map do |staff, own|
      others.select { |other| other.staff_id == staff.id }
            .select { |other| own.any? { |slot| ScheduleSlot.ranges_overlap?(slot.real_range, other.real_range) } }
            .group_by(&:work_date).sort.map do |day, list|
              times = list.sort_by(&:start_minute).map(&:time_range_label).uniq.join("、")
              "#{staff.name}さんは、#{DAY_WORDS[(day - date).to_i]}（#{day.month}月#{day.day}日）の時間割（#{times}）と時間が重なっています。"
            end
    end
  end
end
