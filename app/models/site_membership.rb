# 現場の責任者(manager)が担当する現場
class SiteMembership < ApplicationRecord
  belongs_to :site
  belongs_to :user

  validates :user_id, uniqueness: { scope: :site_id }
end
