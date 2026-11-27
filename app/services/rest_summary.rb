# その日・その現場の時間割から、1人ずつの休憩(休憩と待機のコマ)の合計を数える。
# 時間割の画面で、休憩の偏りと「休憩が1コマも無い人」を見えるようにするために使う。
# 1人が別の班にも入っている日は、班をまたいで合計する
class RestSummary
  OFF_DUTY_TYPES = %w[rest standby].freeze

  Extremes = Struct.new(:least_minutes, :least_staffs, :most_minutes, keyword_init: true)

  def initialize(date = Current.work_date)
    @slots = ScheduleSlot.where(work_date: date).includes(:staff, :rotation_group).to_a
    # 時間割に出てくる人は全員(休憩0分の人も)数える
    @minutes = @slots.each_with_object({}) do |slot, minutes|
      off_duty = OFF_DUTY_TYPES.include?(slot.slot_type) ? minutes_of(slot) : 0
      minutes[slot.staff_id] = minutes.fetch(slot.staff_id, 0) + off_duty
    end
  end

  # その人のその日の休憩(分)
  def minutes_for(staff) = @minutes.fetch(staff.id, 0)

  # その人の休憩の合計に、ほかの班の表に書かれた休憩・待機のコマが入っているか
  # (班をまたいで休憩回しを共有する日は、休憩回しの人の休憩はいちばん多く入った班に書かれる)
  def includes_other_groups?(staff, group)
    @slots.any? { |slot| slot.staff_id == staff.id && slot.rotation_group_id != group.id && OFF_DUTY_TYPES.include?(slot.slot_type) }
  end

  # その班の時間割に出てくる人のうち、その日に休憩が1コマも無い人
  def resting_none_in(group)
    @slots.select { |slot| slot.rotation_group_id == group.id }.map(&:staff).uniq.select { |staff| minutes_for(staff).zero? }
  end

  # その班の時間割に出てくる人のうち、休憩(slot_type が rest)のコマが1つも無い人。
  # 交代なしの配置の班で使う(必要な時間の外は待機になり、休憩の時間を決めないと休めないので、待機は数えない)
  def without_break_in(group)
    slots = @slots.select { |slot| slot.rotation_group_id == group.id }
    slots.map(&:staff).uniq.reject { |staff| @slots.any? { |slot| slot.staff_id == staff.id && slot.rest? } }
  end

  # その日の全体で、いちばん休憩が少ない人と多い人。時間割が無ければ nil
  def extremes
    return nil if @minutes.empty?

    least = @minutes.values.min
    least_ids = @minutes.select { |_, minutes| minutes == least }.keys
    least_staffs = @slots.map(&:staff).uniq.select { |staff| least_ids.include?(staff.id) }.sort_by(&:name)
    Extremes.new(least_minutes: least, least_staffs:, most_minutes: @minutes.values.max)
  end

  private

  # 夜中の0時をまたぐコマ(23:30〜翌00:30)も、その長さで数える
  def minutes_of(slot) = slot.duration_minutes
end
