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
    return "☕ 休憩" if rest?
    return "🔄 待機" if standby?
    post&.name || ""
  end

  def color_class
    return "cell-rest" if rest?
    return "cell-standby" if standby?

    name = display_name
    return "cell-empty" if name.blank?

    color_index = name.bytes.sum % 8
    "cell-palette-#{color_index}"
  end

  validates :start_time, presence: true
  validates :end_time, presence: true
end
