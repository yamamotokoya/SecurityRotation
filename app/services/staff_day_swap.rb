# 時間割マトリクスの列見出し(スタッフ名)のドラッグで、2人のその日の
# ローテーションを丸ごと入れ替える。同じグループの中でも、別のグループ同士
# (例: 「正門・東口」の山本 ↔ 「駐車場」の鈴木)でも使える。
#
# 枠(配置場所・時間帯・種別)はそのままで、担当者だけを入れ替える。
# 休憩回しの人と、ローテーションに入っていない配置(交代ありの配置など)の人の入れ替えにも使う(作り手の声 2026-11-27。
# 2026-11-26 にいったん外したが戻した)。
# - 時間割のマスの変更(ScheduleOverride。休憩にする・必要な時間の配置場所に回す)は、その1日と一緒に相手へ移す
#   (a の 10:00 を休憩にしてあれば、入れ替えたあとは b の 10:00 が休憩)。変更は人と時刻で引くので、ローテーションを問わず移す
# - 別グループ同士のときは、グループの所属と自動配置の結果(WorkDay)も入れ替え、
#   あとで時間割を作り直しても元に戻らないようにする
# - 休憩回しを共有している日は、その日の共有の記録(WorkDay#shared_relief の持ち場の人・休憩回しの人)の2人も入れ替える
#   (作り直したときに、2人が元の役に戻らないように)
#
# 来る時刻(RotationGroupStaff#arrival_minute。当日の朝に足した人)は人についていく(作り手に伝えた決め 2026-11-25)。
# 入れ替えると、だれかが自分の来る時刻より前のコマを受け持つことになるなら、入れ替えない(同じローテーションの中でも)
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
    check_arrivals!

    ApplicationRecord.transaction do
      swap_slots!
      swap_overrides!
      swap_shared_records!
      if cross_group?
        swap_memberships!
        swap_assignments!
      end
    end
  end

  private

  # 2人それぞれが受け取るコマ(相手の今のコマ)に、自分の来る時刻より前のものがあれば止める
  def check_arrivals!
    arrival_a = RotationGroupStaff.arrivals_on(@date, group_ids: groups.map(&:id))[@a]
    arrival_b = RotationGroupStaff.arrivals_on(@date, group_ids: groups.map(&:id))[@b]
    slots = slots_in_groups.to_a
    { @a => [ arrival_a, @b ], @b => [ arrival_b, @a ] }.each do |staff_id, (arrival, other)|
      next unless arrival
      next unless slots.any? { |slot| slot.staff_id == other && slot.start_minute < arrival }

      raise Error, "#{RotationGroupStaff.arrival_text(Staff.find(staff_id), arrival)}るため、入れ替えられません。"
    end
    @arrivals = { @a => arrival_a, @b => arrival_b }.compact
  end

  # 入れ替えるローテーション: 押した2つと、それぞれが休憩回しを共有するまとまりのローテーション
  # (休憩回しの人は、まとまりのいくつものローテーションの表にコマがあるので、その全部を入れ替える。
  # 押した名前のローテーションだけだと、1日の残りが元の人に残って重なる)
  def groups
    @groups ||= [ @group_a, @group_b ].flat_map { |group| RotationScheduleGenerator.bundle_for(group, @date) }.uniq
  end

  def cross_group? = groups.size > 1

  def slots_in_groups
    ScheduleSlot.where(work_date: @date, rotation_group: groups, staff_id: [ @a, @b ])
  end

  def swap_slots!
    slots_in_groups.update_all([ "staff_id = CASE staff_id WHEN ? THEN ? ELSE ? END", @a, @b, @a ])
  end

  # 同じグループ・時刻に2人ともマスの変更があると一意制約にかかるので、
  # 書き換えではなく作り直す(変更は人と時刻で引くので、ローテーションを問わず2人の分を移す)
  def swap_overrides!
    overrides = ScheduleOverride.where(work_date: @date, staff_id: [ @a, @b ])
    rows = overrides.map do |o|
      o.attributes.except("id", "created_at", "updated_at").merge("staff_id" => other(o.staff_id))
    end
    overrides.delete_all
    rows.each { |attrs| ScheduleOverride.create!(attrs) }
  end

  def swap_shared_records!
    site_id = @group_a.site_id
    records = SharedReliefScheduler.shared_records(site_id, @date)
    return if records.empty?

    swapped = records.map do |record|
      record.merge("regulars" => Array(record["regulars"]).to_h { |gid, ids| [ gid, Array(ids).map { |id| other(id.to_i) } ] },
                   "reliever_ids" => Array(record["reliever_ids"]).map { |id| other(id.to_i) })
    end
    value = SharedReliefScheduler.saved(site_id, @date).except("group_ids", "regulars", "reliever_ids")
    SharedReliefScheduler.save!(site_id, @date, value.merge("shared" => swapped))
  end

  # ローテーションのメンバーも入れ替える(a の入っていたローテーションには b が、b の入っていたローテーションには a が入る)。
  # 来る時刻(RotationGroupStaff の先頭)は人についていく
  def swap_memberships!
    rows = RotationGroupStaff.where(work_date: @date, rotation_group_id: groups.map(&:id), staff_id: [ @a, @b ]).to_a
    pairs = rows.map { |row| [ row.rotation_group_id, other(row.staff_id) ] }
    RotationGroupStaff.where(id: rows.map(&:id)).delete_all
    pairs.uniq.each { |group_id, staff_id| RotationGroupStaff.find_or_create_by!(rotation_group_id: group_id, staff_id:, work_date: @date) }
    RotationGroupStaff.restore_arrivals!(@date, @arrivals, group_ids: groups.map(&:id))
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
