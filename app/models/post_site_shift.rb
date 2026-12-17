# 配置場所の「必要な勤務」の1行(勤務を分けた現場だけ。Post の先頭の「必要な勤務」)。
# 行の無い配置場所は全部の勤務で使う。書くのは Post#set_shifts!(配置場所の画面・ローテーションの勤務ごとの欄)だけ。
# 消すのは Post#clear_shifts!(ローテーションから外したとき)・勤務を消したとき・分けるのをやめたとき
class PostSiteShift < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post
  belongs_to :site_shift

  validates :site_shift_id, uniqueness: { scope: :post_id }
  # 会社・現場をまたいだ勤務はつながない
  validate { errors.add(:site_shift, "が見つかりません") if post && site_shift && post.site_id != site_shift.site_id }
end
