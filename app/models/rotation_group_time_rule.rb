class RotationGroupTimeRule < ApplicationRecord
  belongs_to :rotation_group

  validates :start_time, presence: true
  validates :slot_duration_minutes, presence: true, numericality: { greater_than: 0 }
end
