class ScheduleSlot < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new

  belongs_to :rotation_group
  belongs_to :staff
  belongs_to :post, optional: true

  # ★ 追加: 日付(work_date)の指定が無ければ、編集中の日付として扱う
  attribute :work_date, :date, default: -> { Current.work_date }

  enum :slot_type, { duty: 0, rest: 1, standby: 2 }

  def display_name
    return custom_title if custom_title.present?
    return "休憩" if rest?
    return "待機" if standby?
    post&.name || ""
  end

  # 時間割のマスの見た目。配置場所ごとの色分けはしない(色が多いと読みにくいという現場の声)。
  # 持ち場は白地に紺の文字、休憩は薄い灰色、待機は点線の枠で分ける(application.css の .cell-*)
  def color_class
    return "cell-rest" if rest?
    return "cell-standby" if standby?
    return "cell-empty" if display_name.blank?

    "cell-duty"
  end

  validates :start_time, presence: true
  validates :end_time, presence: true

  # 勤務日の0時からの分(夜勤の翌日のコマは翌日の分。決まりは ShiftClock の先頭)。
  # 翌日かどうかは、作ったときに残した next_day に従う(班の今の開始・終了時刻からは決めない)
  def start_minute = ShiftClock.with_next_day(start_time, next_day)

  def end_minute
    minute = ShiftClock.with_next_day(end_time, next_day)
    minute += ShiftClock::DAY_MINUTES while minute <= start_minute
    minute
  end

  def duration_minutes = end_minute - start_minute

  # 「22:00」「翌02:00」
  def start_label = ShiftClock.label(start_minute)
  def end_label = ShiftClock.label(end_minute)
  def time_range_label = "#{start_label}〜#{end_label}"

  # 実際の日時の範囲(夜勤の翌日のコマは翌日の日時)。勤務日をまたいだ重なり(夜勤明けの朝など)を見るのに使う
  def real_range = ShiftClock.at(work_date, start_minute)...ShiftClock.at(work_date, end_minute)

  def self.ranges_overlap?(a, b) = a.begin < b.end && b.begin < a.end

  # 時間割を作るときに、コマをまとめて書く(1件ずつ create! すると、人の多い班・交代の短い班で遅いので)。
  # 1件ずつ作るときと同じ値になるよう、モデルで値をそろえて(時刻の型・既定値)検証してから書く。
  # コールバックは無い。作った時刻・直した時刻は、まとめて同じ時刻を入れる。
  # 今の現場の班・今の会社のスタッフでなければ書かない(会社・現場をまたいで書かない)
  def self.insert_built!(attribute_list)
    return if attribute_list.empty?

    slots = attribute_list.map { |attrs| new(attrs).tap(&:validate!) }
    group_ids = slots.map(&:rotation_group_id).uniq
    staff_ids = slots.map(&:staff_id).uniq
    if RotationGroup.where(id: group_ids).count != group_ids.size || Staff.where(id: staff_ids).count != staff_ids.size
      raise ActiveRecord::RecordNotFound, "今の現場・会社のローテーションとスタッフにだけコマを書けます"
    end

    now = Time.current
    insert_all!(slots.map { |slot| slot.attributes.except("id").merge("created_at" => now, "updated_at" => now) }, record_timestamps: false)
  end
end
