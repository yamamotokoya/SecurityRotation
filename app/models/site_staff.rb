# スタッフがその現場で働く記録。その現場の責任者が付ける備考(取り扱いの注意点)と、
# 手で付けた評価(grade_override: "S"〜"D"。nil なら出勤日数で自動。くわしくは Staff の先頭)は、
# 現場ごとに別に持つ。評価はスタッフ本人には見せない(責任者の画面だけで使う)。
# score_adjustment(以前のスコア補正)は引き継ぎのために残しているだけで、使わない。
class SiteStaff < ApplicationRecord
  belongs_to :site
  belongs_to :staff

  validates :staff_id, uniqueness: { scope: :site_id }
  validates :grade_override, inclusion: { in: Staff::GRADES.keys, message: "を選んでください" }, allow_nil: true
end
