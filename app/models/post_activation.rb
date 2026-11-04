# 「配置場所登録」と「その配置場所が本日必要かどうか」を分離するための
# レコード。スタッフの WorkHistory（出勤登録）と同じ考え方で、
# ポスト×日付の単位で「今日は必要」を記録する。
class PostActivation < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post

  validates :active_date, presence: true
  validates :post_id, uniqueness: { scope: :active_date }

  # solo: 循環グループに入っている配置場所を、その日はグループで回さず単独交代で使う

  # その日に必要な配置場所と、単独で使うかどうか({ post_id => solo })
  def self.entries_on(date) = where(active_date: date).pluck(:post_id, :solo).to_h

  # その日に必要にする(すでに必要なら、使い方だけ切り替える)
  def self.set!(post, date, solo: false)
    activation = find_or_initialize_by(post:, active_date: date)
    activation.update!(solo:)
    activation
  end

  # ★ 追加: 指定日の「必要」設定を、entries({ post_id => solo })の内容にまるごと置き換える
  # (ひな形の適用・指定日からのコピーで使う)
  def self.replace_on!(date, entries)
    transaction do
      where(active_date: date).where.not(post_id: entries.keys).delete_all
      Post.where(id: entries.keys).find_each { |post| set!(post, date, solo: entries[post.id]) }
    end
  end
end
