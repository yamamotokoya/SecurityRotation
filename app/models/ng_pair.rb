class NgPair < ApplicationRecord
  include SiteScoped
  belongs_to :staff, class_name: "Staff"
  belongs_to :ng_staff, class_name: "Staff"

  validates :ng_staff_id, uniqueness: { scope: :staff_id, message: "は既にNG指定されています" }
  validate :cannot_ng_myself

  private

  def cannot_ng_myself
    if staff_id == ng_staff_id
      errors.add(:ng_staff_id, "に自分自身を指定することはできません")
    end
  end
end
