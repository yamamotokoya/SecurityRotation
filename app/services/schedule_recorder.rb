# 時間割を「記録」に書き写す(決まりは ScheduleRecordDay の先頭)。
# RecordSchedulesJob から、現場ごとに今の現場(Current.site)を切り替えて呼ぶ。
#
#   ScheduleRecorder.record_all!                   # 全会社・全現場の、終わりを過ぎた日を書き写す
#   ScheduleRecorder.new(site).recordable_at(date) # その日を書き写す予定の時刻
#   ScheduleRecorder.preserve!(slots)              # 消す前のコマを先に残す(先取り)
class ScheduleRecorder
  # 1つの現場で失敗しても、ほかの現場は書き写す。書き写した日数を返す
  def self.record_all!(now: Time.current)
    Site.find_each.sum do |site|
      Current.set(site:, tenant_required: true) { new(site).record_due!(now:) }
    rescue StandardError => e
      Rails.error.report(e, context: { site_id: site.id })
      0
    end
  end

  # これから消すコマのうち、まだ書き写していない日(今日以前)の分を、先に記録へ残す。
  # 現場の絞り込みを通さずに読むので、ほかの現場のコマ(応援のスタッフなど)もその現場の記録に残る
  def self.preserve!(slots, today: Date.current)
    slots = ScheduleSlot.unscoped.where(id: slots.where(work_date: ..today).select(:id)).to_a
    return 0 if slots.empty?

    groups = RotationGroup.unscoped.where(id: slots.map(&:rotation_group_id)).index_by(&:id)
    posts = Post.unscoped.where(id: slots.map(&:post_id)).index_by(&:id)
    staffs = Staff.unscoped.where(id: slots.map(&:staff_id)).index_by(&:id)
    recorded = ScheduleRecordDay.unscoped.where(site_id: groups.values.map(&:site_id), work_date: slots.map(&:work_date))
                                .pluck(:site_id, :work_date).to_set
    now = Time.current

    rows = slots.filter_map do |slot|
      site_id = groups[slot.rotation_group_id]&.site_id
      next if site_id.nil? || recorded.include?([ site_id, slot.work_date ])

      ScheduleRecord.attributes_from(slot, staff: staffs[slot.staff_id], post: posts[slot.post_id], group: groups[slot.rotation_group_id])
                    .merge(site_id:, early: true, created_at: now, updated_at: now)
    end
    ScheduleRecord.insert_all!(rows) if rows.any?
    rows.size
  end

  def initialize(site)
    @site = site
  end

  # 終わりを過ぎていて、まだ書き写していない日をすべて書き写す。書き写した日数を返す
  def record_due!(now: Time.current)
    pending_dates(now.to_date).count do |date|
      recordable_at(date) <= now && record!(date)
    end
  end

  # その日を書き写す予定の時刻(班の終業とコマの終わりのうち一番遅い時刻 + 余裕。分からなければ翌朝6時)
  def recordable_at(date)
    groups = groups_on(date).index_by(&:id)
    ends = groups.values.filter_map { |group| work_end(date, group) }
    slots_on(date).distinct.pluck(:rotation_group_id, :start_time, :end_time).each do |group_id, start_time, end_time|
      ends << slot_end(date, groups[group_id], start_time, end_time)
    end
    return start_of(date) + 1.day + ScheduleRecordDay::FALLBACK_HOUR.hours if ends.empty?

    ends.max + ScheduleRecordDay::RECORD_GRACE
  end

  def recorded?(date) = days.exists?(work_date: date)

  # その日の時間割を書き写す。先取りの分もまとめる。すでに書き写していれば何もしない(false)
  def record!(date)
    return false if recorded?(date)

    ScheduleRecordDay.transaction do
      early = ScheduleRecord.unscoped.where(site_id: @site.id, work_date: date).early_unattached
      early_keys = early.map(&:key)
      slots = slots_on(date).includes(:staff, :post, :rotation_group).order(:start_time, :rotation_group_id, :id).to_a
      day = days.create!(work_date: date, recorded_at: Time.current, records_count: 0)
      rows = slots.filter_map do |slot|
        attributes = ScheduleRecord.attributes_from(slot)
        # 先取りしたのと同じコマ(消す前に残した分)は二重にしない
        next if (i = early_keys.index(ScheduleRecord.key_of(attributes))) && early_keys.delete_at(i)

        attributes.merge(site_id: @site.id, schedule_record_day_id: day.id, created_at: day.recorded_at, updated_at: day.recorded_at)
      end
      ScheduleRecord.insert_all!(rows) if rows.any?
      attached = early.update_all(schedule_record_day_id: day.id)
      day.update_columns(records_count: rows.size + attached)
    end
    true
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    # ほかのジョブが先に書き写した
    false
  end

  private

  def days = ScheduleRecordDay.unscoped.where(site_id: @site.id)

  def group_ids = RotationGroup.unscoped.where(site_id: @site.id).select(:id)

  def slots_on(date) = ScheduleSlot.unscoped.where(rotation_group_id: group_ids, work_date: date)

  # 時間割か先取りの分があって、まだ書き写していない今日までの日。
  # 書き写した日は除いて探す(schedule_slots の班・日付の索引だけで引ける)
  def pending_dates(today)
    recorded = days.select(:work_date)
    dates = ScheduleSlot.unscoped.where(rotation_group_id: group_ids, work_date: ..today)
                        .where.not(work_date: recorded).distinct.pluck(:work_date)
    dates |= ScheduleRecord.unscoped.where(site_id: @site.id, work_date: ..today).early_unattached.distinct.pluck(:work_date)
    dates.sort
  end

  def groups_on(date)
    RotationGroup.unscoped.where(id: slots_on(date).select(:rotation_group_id))
  end

  def start_of(date) = Time.zone.local(date.year, date.month, date.day)

  def minutes(time) = time.hour * 60 + time.min

  def at(date, time) = start_of(date) + minutes(time).minutes

  # 班のその日の終業の時刻。終業が始業以前なら日付をまたぐ夜勤として翌日の時刻にする
  def work_end(date, group)
    return nil if group.start_time.nil? || group.end_time.nil?

    overnight?(group) ? at(date + 1, group.end_time) : at(date, group.end_time)
  end

  def overnight?(group) = group && group.start_time && group.end_time && minutes(group.end_time) <= minutes(group.start_time)

  # コマの終わりの時刻。夜勤の班で始業より前に始まるコマは翌日、終わりが始まり以前のコマも翌日にまたぐ
  def slot_end(date, group, start_time, end_time)
    day = overnight?(group) && minutes(start_time) < minutes(group.start_time) ? date + 1 : date
    day += 1 if minutes(end_time) <= minutes(start_time)
    at(day, end_time)
  end
end
