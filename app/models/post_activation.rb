# 「配置場所登録」と「その配置場所が本日必要かどうか」を分離するための
# レコード。スタッフの WorkHistory（出勤登録）と同じ考え方で、
# ポスト×日付の単位で「今日は必要」を記録する。
class PostActivation < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post

  validates :active_date, presence: true
  validates :post_id, uniqueness: { scope: :active_date }

  # ★ 追加: 指定日の「必要」設定を、post_ids の内容にまるごと置き換える
  # (ひな形の適用・指定日からのコピーで使う)
  def self.replace_on!(date, post_ids)
    transaction do
      where(active_date: date).where.not(post_id: post_ids).delete_all
      existing = where(active_date: date).pluck(:post_id)
      Post.where(id: post_ids - existing).find_each { |post| create!(post:, active_date: date) }
    end
  end
end
