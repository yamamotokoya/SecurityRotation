class StaffQualification < ApplicationRecord
  belongs_to :staff
  belongs_to :qualification

  validates :qualification_id, uniqueness: { scope: :staff_id }
end
