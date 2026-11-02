# 「基本は巡回順序通りだが、特定の時間だけ例外の配置場所（または休憩）に
# したい」を実現するための永続的な例外ルール。RotationGroupTimeRule
# (交代時間の例外)と同じ考え方で、スタッフ×時間帯を指定して固定する。
#
# 時間割の再生成（一括生成・設定変更・巡回順序変更など）のたびに
# RotationScheduleGenerator が参照し、該当するスタッフ・時間帯のコマだけを
# 通常の巡回順序の代わりにこの内容（配置場所 or 休憩）へ差し替える。
class ScheduleOverride < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new

  belongs_to :rotation_group
  belongs_to :staff
  belongs_to :post, optional: true

  # ★ 追加: 日付(work_date)の指定が無ければ、編集中の日付として扱う
  attribute :work_date, :date, default: -> { Current.work_date }

  # duty: 特定の配置場所に固定する例外（既定）
  # rest: 巡回順序を無視して休憩に固定する例外
  enum :slot_type, { duty: 0, rest: 1, standby: 2 }

  validates :start_time, presence: true
  validates :staff_id, uniqueness: { scope: [ :rotation_group_id, :start_time ] }
  validates :post_id, presence: true, if: :duty?
end
