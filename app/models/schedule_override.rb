# 「基本は巡回順序通りだが、特定の時間だけ例外の配置場所にしたい」を
# 実現するための永続的な例外ルール。RotationGroupTimeRule(交代時間の例外)
# と同じ考え方で、スタッフ×時間帯を指定して配置場所を固定する。
#
# 時間割の再生成（一括生成・設定変更・巡回順序変更など）のたびに
# RotationScheduleGenerator が参照し、該当するスタッフ・時間帯のコマだけを
# 通常の巡回順序の代わりにこの配置場所へ差し替える。
class ScheduleOverride < ApplicationRecord
  belongs_to :rotation_group
  belongs_to :staff
  belongs_to :post

  validates :start_time, presence: true
  validates :staff_id, uniqueness: { scope: [ :rotation_group_id, :start_time ] }
end
