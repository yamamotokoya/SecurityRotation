# スタッフがその現場で働く記録。その現場の責任者が付ける備考(取り扱いの
# 注意点)とスコア補正は、現場ごとに別に持つ。
class SiteStaff < ApplicationRecord
  belongs_to :site
  belongs_to :staff

  validates :staff_id, uniqueness: { scope: :site_id }
end
