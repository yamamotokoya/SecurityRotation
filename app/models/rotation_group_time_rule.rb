class RotationGroupTimeRule < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new

  belongs_to :rotation_group

  validates :start_time, presence: true
  validates :slot_duration_minutes, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: RotationGroup::MIN_SLOT_MINUTES }
end
