# 時間割マトリクスの列見出し(スタッフ名)のドラッグで、2人のその日の
# ローテーションを丸ごと入れ替える。同じグループの中でも、別のグループ同士
# (例: 「正門・東口」の山本 ↔ 「駐車場」の鈴木)でも使える。
#
# 枠(配置場所・時間帯・種別)はそのままで、担当者だけを入れ替える。例外配置
# (ScheduleOverride)も「その席に付いたもの」として一緒に入れ替える。
# 別グループ同士のときは、グループの所属と自動配置の結果(WorkDay)も入れ替え、
# あとで時間割を作り直しても元に戻らないようにする。
class StaffDaySwap
  class Error < StandardError; end

  def initialize(date:, staff_a_id:, group_a:, staff_b_id:, group_b:)
    @date = date
    @a = staff_a_id.to_i
    @b = staff_b_id.to_i
    @group_a = group_a
    @group_b = group_b
  end

  def call
    raise Error, "入れ替え対象のスタッフが正しくありません。" if @a.zero? || @b.zero? || @a == @b
    raise Error, "対象のスタッフの時間割が見つかりません。" unless @group_a.slots_on(@date).exists?(staff_id: @a) && @group_b.slots_on(@date).exists?(staff_id: @b)
    raise Error, "入れ替えると、ほかのローテーションの時間割と同じ時間に重なる人が出ます。" if double_booking?

    ApplicationRecord.transaction do
      swap_slots!
      swap_overrides!
      # 「配置場所は固定」の班は、持ち場(どの配置場所に留まるか)も記録から作り直すので、記録の2人も入れ替える
      SharedReliefScheduler.swap_in_stay_records!(@group_a.site_id, @date, @a, @b)
      if cross_group?
        swap_memberships!
        swap_assignments!
      end
    end
  end

  private

  def groups = [ @group_a, @group_b ].uniq
  def cross_group? = @group_a != @group_b

  def slots_in_groups
    ScheduleSlot.where(work_date: @date, rotation_group: groups, staff_id: [ @a, @b ])
  end

  def swap_slots!
    slots_in_groups.update_all([ "staff_id = CASE staff_id WHEN ? THEN ? ELSE ? END", @a, @b, @a ])
  end

  # 同じグループ・時刻に2人とも例外配置があると一意制約にかかるので、
  # 書き換えではなく作り直す
  def swap_overrides!
    overrides = ScheduleOverride.where(work_date: @date, rotation_group: groups, staff_id: [ @a, @b ])
    rows = overrides.map do |o|
      o.attributes.except("id", "created_at", "updated_at").merge("staff_id" => other(o.staff_id))
    end
    overrides.delete_all
    rows.each { |attrs| ScheduleOverride.create!(attrs) }
  end

  def swap_memberships!
    @group_a.rotation_group_staffs.where(work_date: @date, staff_id: @a).delete_all
    @group_b.rotation_group_staffs.where(work_date: @date, staff_id: @b).delete_all
    @group_a.rotation_group_staffs.find_or_create_by!(staff_id: @b, work_date: @date)
    @group_b.rotation_group_staffs.find_or_create_by!(staff_id: @a, work_date: @date)
  end

  # 自動配置画面の割り当て(待機の人を含む)も入れ替え、2人の配置理由は「手動で変更」にする
  def swap_assignments!
    work_day = WorkDay.for(@date)
    assignments = work_day.assignments.transform_values { |ids| Array(ids).map { |id| other(id.to_i) } }
    notes = work_day.assignment_notes.deep_dup
    assignments.each do |post_id, ids|
      ([ @a, @b ] & ids).each do |staff_id|
        reasons = ((notes[post_id] ||= { "reasons" => {}, "warnings" => [] })["reasons"] ||= {})
        reasons.delete(other(staff_id).to_s) unless ids.include?(other(staff_id))
        reasons[staff_id.to_s] = [ "手動で変更" ]
      end
    end
    unassigned = work_day.unassigned_staff_ids.map { |id| other(id.to_i) }
    work_day.update!(assignments:, assignment_notes: notes, unassigned_staff_ids: unassigned)
  end

  def other(staff_id)
    { @a => @b, @b => @a }.fetch(staff_id, staff_id)
  end

  # 入れ替え後に相手のコマを受け持つと、その人がこの2グループの外で持って
  # いるコマと時間が重ならないか
  def double_booking?
    # ほかの現場で入っているコマも重なりとして見る(スタッフは会社ごとなので、ほかの会社のコマは入らない)。
    # 夜勤は翌朝まで続くので、前の日・次の日のコマとも実際の日時で比べる(ShiftClock の先頭)
    outside = ScheduleSlot.unscoped.where(work_date: (@date - 1)..(@date + 1), staff_id: [ @a, @b ])
                          .where.not(work_date: @date, rotation_group_id: groups.map(&:id)).to_a
    return false if outside.empty?

    slots_in_groups.any? do |slot|
      newcomer = other(slot.staff_id)
      outside.any? { |o| o.staff_id == newcomer && ScheduleSlot.ranges_overlap?(slot.real_range, o.real_range) }
    end
  end
end
