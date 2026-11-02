class RotationGroupTimeRule < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new

  belongs_to :rotation_group

  validates :start_time, presence: true
  validates :slot_duration_minutes, presence: true, numericality: { greater_than: 0 }
end
