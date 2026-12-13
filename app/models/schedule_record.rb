# 書き写した時間割の1コマ(ScheduleRecordDay の先頭に決まりを書いている)。
# スタッフ名・社員番号・配置場所名・班名・時刻を文字で持つので、元のスタッフや
# 配置場所を消しても、時間割を作り直しても、この記録は変わらない。
# 一度書いたら書き換えない(保存済みのものは読み取り専用)。
#
# 時刻は「22:00」の形。夜勤で日をまたいだ時刻は「翌02:00」と書く(日付 work_date は始まった日。
# ShiftClock の先頭)。「翌」は数字より後ろに並ぶので、文字のまま並べ・比べても時刻の順になる。
#
# early(先取り): まだ書き写していない日のコマを、配置場所・班・スタッフを消す前に
# 先に残した分(ScheduleRecorder.preserve!)。消した時刻が created_at。
# その日を書き写すときに書き写しの印へ付け、同じコマを二重には書かない
class ScheduleRecord < ApplicationRecord
  include SiteScoped

  belongs_to :schedule_record_day, optional: true

  # まだ書き写しの印に付いていない先取りの分
  scope :early_unattached, -> { where(early: true, schedule_record_day_id: nil) }

  # 持ち場 / 休憩 / 待機(ScheduleSlot の slot_type と同じ区分を文字で持つ)
  SLOT_TYPES = { "duty" => "持ち場", "rest" => "休憩", "standby" => "待機" }.freeze

  validates :slot_type, inclusion: { in: SLOT_TYPES.keys }
  validates :start_time, :end_time, format: { with: ShiftClock::TEXT }

  def readonly? = persisted? || super

  # 時間割のコマから、記録に書き写す中身を作る。
  # スタッフ・配置場所・班は、現場の絞り込みを通さずに読んだものを渡すこともできる
  def self.attributes_from(slot, staff: slot.staff, post: slot.post, group: slot.rotation_group)
    {
      work_date: slot.work_date,
      slot_type: slot.slot_type,
      start_time: slot.start_label,
      end_time: slot.end_label,
      staff_name: staff&.name,
      employee_number: staff&.employee_number,
      post_name: slot.duty? ? (slot.custom_title.presence || post&.name) : nil,
      # 勤務の写しのローテーションは「早番・東まわり」(RotationGroup#record_name)
      group_name: group&.record_name
    }
  end

  # 同じコマかどうかを見分ける中身(先取りの分と書き写しの分を二重にしないため)
  KEY_COLUMNS = %i[slot_type start_time end_time staff_name employee_number post_name group_name].freeze
  def self.key_of(attributes) = KEY_COLUMNS.map { |column| attributes[column] }
  def key = KEY_COLUMNS.map { |column| self[column] }

  def duty? = slot_type == "duty"
  def slot_type_text = SLOT_TYPES[slot_type]

  # 画面に出す場所の名前。休憩・待機は班の名前を添える
  def place_label
    duty? ? post_name.to_s : "#{slot_type_text}（#{group_name}）"
  end

  def time_range = "#{start_time}〜#{end_time}"

  # その時刻("HH:MM" か "翌HH:MM")にこのコマに入っていたか。
  # 終わりが始まり以前なら日付をまたぐコマ(「翌」を付ける前の書き方の分)
  def covers?(time)
    if start_time < end_time then start_time <= time && time < end_time
    else time >= start_time || time < end_time
    end
  end

  # 実際の日時(夜勤の翌日の分は翌日の日時)。CSV で Excel が日時として読める列に使う
  def starts_at = ShiftClock.at(work_date, ShiftClock.minutes(start_time))

  def ends_at
    minutes = ShiftClock.minutes(end_time)
    minutes += ShiftClock::DAY_MINUTES if minutes <= ShiftClock.minutes(start_time)
    ShiftClock.at(work_date, minutes)
  end

  # 夜勤で日をまたいだ(翌日に入った)コマか
  def next_day? = end_time.start_with?(ShiftClock::NEXT_DAY)

  def same_person?(other)
    staff_name == other.staff_name && employee_number == other.employee_number
  end
end
