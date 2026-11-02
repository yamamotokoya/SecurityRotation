class RotationGroupStaff < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  belongs_to :rotation_group
  belongs_to :staff

  # ★ 追加: 日付(work_date)の指定が無ければ、編集中の日付として扱う
  attribute :work_date, :date, default: -> { Current.work_date }
end
