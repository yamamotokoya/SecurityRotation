# 「平日」「イベント日」のように、その日に必要な配置場所の組み合わせを
# 名前を付けて保存しておくひな形。日付に適用すると、その日の「必要」設定
# (PostActivation)をひな形の内容に置き換える。
#
# 出勤者は毎日変わるため含めない。循環グループに入っている配置場所を
# 単独で使うかどうか(solo)は、配置場所ごとに一緒に覚える。
class DayTemplate < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 10, "ひな形", "つ"
  has_many :day_template_posts, dependent: :destroy
  has_many :posts, through: :day_template_posts

  before_validation { self.name = name.to_s.strip }
  validates :name, presence: true, uniqueness: { scope: :site_id }

  # 指定日に必要な配置場所から、ひな形を作る(同じ名前があれば上書き)
  def self.save_from_date!(name, date)
    transaction do
      template = find_or_initialize_by(name: name.to_s.strip)
      # まだ決めていない日なら、基本の配置場所で作る(その日には書き込まない)
      entries = PostActivation.entries_with_base_on(date)
      template.save!
      template.day_template_posts.where.not(post_id: entries.keys).delete_all
      entries.each { |post_id, solo| template.day_template_posts.find_or_initialize_by(post_id:).update!(solo:) }
      template
    end
  end

  def apply_to!(date)
    PostActivation.replace_on!(date, day_template_posts.pluck(:post_id, :solo).to_h)
  end
end
