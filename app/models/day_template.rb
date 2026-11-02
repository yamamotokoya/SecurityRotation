# 「平日」「イベント日」のように、その日に必要な配置場所の組み合わせを
# 名前を付けて保存しておくひな形。日付に適用すると、その日の「必要」設定
# (PostActivation)をひな形の内容に置き換える。
#
# 出勤者は毎日変わるため含めない。各ポストの循環パターンの選択は、
# もともと日付をまたいで共有しているため、これも含めない。
class DayTemplate < ApplicationRecord
  include SiteScoped
  has_many :day_template_posts, dependent: :destroy
  has_many :posts, through: :day_template_posts

  before_validation { self.name = name.to_s.strip }
  validates :name, presence: true, uniqueness: { scope: :site_id }

  # 指定日に必要な配置場所から、ひな形を作る(同じ名前があれば上書き)
  def self.save_from_date!(name, date)
    transaction do
      template = find_or_initialize_by(name: name.to_s.strip)
      template.post_ids = PostActivation.where(active_date: date).pluck(:post_id)
      template.save!
      template
    end
  end

  def apply_to!(date)
    PostActivation.replace_on!(date, post_ids)
  end
end
