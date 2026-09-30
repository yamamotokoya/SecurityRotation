# 「配置場所登録」と「その配置場所が本日必要かどうか」を分離するための
# レコード。スタッフの WorkHistory（出勤登録）と同じ考え方で、
# ポスト×日付の単位で「今日は必要」を記録する。
class PostActivation < ApplicationRecord
  belongs_to :post

  validates :active_date, presence: true
  validates :post_id, uniqueness: { scope: :active_date }
end
